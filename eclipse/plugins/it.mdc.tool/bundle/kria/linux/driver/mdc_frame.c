// SPDX-License-Identifier: GPL-2.0
/* One open file, one frame in flight. DMA addresses stay in kernel space. */
#include <linux/module.h>
#include <linux/platform_device.h>
#include <linux/of.h>
#include <linux/miscdevice.h>
#include <linux/fs.h>
#include <linux/io.h>
#include <linux/iopoll.h>
#include <linux/uaccess.h>
#include <linux/mutex.h>
#include <linux/kref.h>
#include <linux/slab.h>
#include <linux/mm.h>
#include <linux/dma-mapping.h>
#include <linux/compat.h>
#include <linux/version.h>
#include "mdc_config.h"
#include "mdc_uapi.h"

#if defined(MDC_PROFILE_cdma) || defined(MDC_PROFILE_ddr)
#define USE_DDR
#endif
enum state { EMPTY, LOADED, RUNNING, COMPLETE, FAULT };
struct frame {
    struct miscdevice misc;
    struct mutex lock;
    struct kref refs;
    void __iomem *ctrl, *aux, *data;
    void *in, *out;
    dma_addr_t src, dst;
    enum state state;
    bool online, opened, unsafe;
    unsigned tx, rx;
};
static void destroy(struct kref *ref)
{
    struct frame *d = container_of(ref, struct frame, refs);
#ifndef USE_DDR
    kvfree(d->in);
    kvfree(d->out);
#endif
    kfree(d);
}

#ifdef MDC_PROFILE_cdma
#define CDMA_ERRORS (GENMASK(6,4) | GENMASK(10,8) | BIT(14))
static int reset_cdma(struct frame *d)
{
    u32 s;
    writel(BIT(2), d->aux);
    if (readl_poll_timeout(d->aux,s,!(s & BIT(2)),10,2000000) ||
        readl_poll_timeout(d->aux+4,s,s & BIT(1),10,2000000))
        return -ETIMEDOUT;
    writel(0,d->aux);
    writel(GENMASK(14,12),d->aux+4);
    return readl(d->aux+4) & CDMA_ERRORS ? -EIO : 0;
}
static int transfer(struct frame *d, u32 src, u32 dst, u32 bytes)
{
    u32 s;
    writel(GENMASK(14,12),d->aux+4);
    s=readl(d->aux+4);
    if (!(s & BIT(1)) || (s & (BIT(12)|CDMA_ERRORS))) return -EIO;
    writel(src,d->aux+0x18);
    writel(dst,d->aux+0x20);
    dma_wmb();
    writel(bytes,d->aux+0x28);
    if (readl_poll_timeout(d->aux+4,s,(s & CDMA_ERRORS) ||
        ((s & BIT(12)) && (s & BIT(1))),0,2000000) || (s & CDMA_ERRORS)) {
        d->unsafe = reset_cdma(d)!=0;
        return -EIO;
    }
    dma_rmb();
    return 0;
}
#endif
#ifdef MDC_PROFILE_fifo
#define TX_COMPLETE BIT(27)
#define RX_COMPLETE BIT(26)
#define FIFO_ERRORS (GENMASK(31,28)|BIT(25)|BIT(18)|BIT(16))
/* Keep at most one TX packet outstanding. Drain RX while waiting for TX
 * so store-and-forward never requires a FIFO as large as the frame. */
static void send_packet(struct frame *d)
{
    unsigned n=min(1024u,MDC_INPUT_WORDS-d->tx), i;
    if (readl(d->aux+0xc)<n) return;
    writel(TX_COMPLETE,d->aux);
    for (i=0;i<n;++i)
        writeq(le64_to_cpu(((__le64 *)d->in)[d->tx++]),d->data);
    wmb();
    writel(n*8,d->aux+0x14);
}
static int poll_fifo(struct frame *d, u32 s)
{
    unsigned i;
    if (s & FIFO_ERRORS) return -EIO;
    if (readl(d->aux+0x1c)) {
        if (d->rx>=MDC_OUTPUT_WORDS || readl(d->aux+0x24)!=MDC_PACKET_WORDS*8)
            return -EIO;
        for (i=0;i<MDC_PACKET_WORDS;++i)
            ((__le64 *)d->out)[d->rx++]=cpu_to_le64(readq(d->data+0x1000));
        writel(RX_COMPLETE,d->aux);
    }
    if (!d->tx || (s & TX_COMPLETE)) {
        if (d->tx<MDC_INPUT_WORDS) send_packet(d);
        else if (d->rx==MDC_OUTPUT_WORDS) return 1;
    }
    return 0;
}
#endif

static int load(struct frame *d)
{
#ifdef MDC_PROFILE_mm
    unsigned i;
    for (i=0;i<MDC_INPUT_WORDS;i++)
        writeq(le64_to_cpu(((__le64 *)d->in)[i]),d->aux+8*i);
    if (readq(d->aux+MDC_INPUT_BYTES-8)!=le64_to_cpu(((__le64 *)d->in)[i-1]))
        return -EIO;
#elif defined(MDC_PROFILE_cdma)
    return transfer(d,d->src,0xa0080000,MDC_INPUT_BYTES);
#endif
    return 0;
}
static int launch(struct frame *d, u32 mode)
{
#ifdef MDC_PROFILE_fifo
    if (readl(d->aux+0x1c) || (readl(d->aux) & FIFO_ERRORS)) return -EIO;
    writel(0,d->aux+4);
    writel(~0u,d->aux);
    writel((mode<<24)|4,d->ctrl);
    writel(MDC_PACKET_WORDS,d->ctrl+4);
    writel((mode<<24)|1,d->ctrl);
    d->tx=d->rx=0;
    send_packet(d);
#elif defined(MDC_PROFILE_ddr)
    if ((readl(d->ctrl) & 0x14)!=4) return -EIO;
    writel(lower_32_bits(d->src),d->ctrl+0x10);
    writel(upper_32_bits(d->src),d->ctrl+0x14);
    writel(lower_32_bits(d->dst),d->ctrl+0x1c);
    writel(upper_32_bits(d->dst),d->ctrl+0x20);
    dma_wmb();
    d->unsafe=true;
    writel((mode<<24)|1,d->ctrl);
#else
    u32 s;
    writel(MDC_INPUT_TOKENS-1,d->ctrl+4);
    writel(MDC_OUTPUT_TOKENS-1,d->ctrl+8);
    if (readl(d->ctrl+4)!=MDC_INPUT_TOKENS-1 ||
        readl(d->ctrl+8)!=MDC_OUTPUT_TOKENS-1) return -EIO;
    writel((mode<<24)|1,d->ctrl);
    s=readl(d->ctrl);
    if ((s>>24)!=mode || !(s & 6)) return -EIO;
#endif
    return 0;
}
static int wait_frame(struct frame *d, struct mdc_wait_result *w)
{
    ktime_t end=ktime_add_ms(ktime_get(),w->timeout_ms);
    do {
#ifdef MDC_PROFILE_fifo
        int rc;
        w->status=readl(d->aux);
        rc=poll_fifo(d,w->status);
        if (rc) return rc<0 ? rc : 0;
#elif defined(MDC_PROFILE_ddr)
        w->status=readl(d->ctrl);
        if (w->status & BIT(4)) return -EIO;
        if (w->status & BIT(1)) {
            dma_rmb();
            d->unsafe=false;
            return 0;
        }
#else
        w->status=readl(d->ctrl);
        if ((w->status & 6)==4) return 0;
#endif
        cpu_relax();
        cond_resched();
    } while (ktime_before(ktime_get(),end));
    return -ETIMEDOUT;
}
static int fetch(struct frame *d)
{
#ifdef MDC_PROFILE_mm
    unsigned i;
    for (i=0;i<MDC_OUTPUT_WORDS;i++)
        ((__le64 *)d->out)[i]=cpu_to_le64(readq(d->aux+0x40000+8*i));
#elif defined(MDC_PROFILE_cdma)
    return transfer(d,0xa00c0000,d->dst,MDC_OUTPUT_BYTES);
#endif
    return 0;
}
static long command(struct frame *d, unsigned cmd, void __user *arg)
{
    struct mdc_buffer b;
    struct mdc_wait_result w;
    struct mdc_info info={MDC_ABI_VERSION,2,MDC_BUFFER_BYTES,1};
    u32 mode;
    int rc;
    if (!d->online) return -ENODEV;
    if (d->state==FAULT) return -EIO;
    switch (cmd) {
    case MDC_GET_INFO:
        return copy_to_user(arg,&info,sizeof(info)) ? -EFAULT : 0;
    case MDC_LOAD:
    case MDC_FETCH:
        if (copy_from_user(&b,arg,sizeof(b))) return -EFAULT;
        if (!b.data || b.reserved) return -EINVAL;
        if (cmd==MDC_LOAD) {
            if (d->state!=EMPTY || b.length!=MDC_INPUT_BYTES) return -EINVAL;
            if (copy_from_user(d->in,u64_to_user_ptr(b.data),b.length)) return -EFAULT;
            rc=load(d);
            d->state=rc ? FAULT : LOADED;
        } else {
            if (d->state!=COMPLETE || b.length!=MDC_OUTPUT_BYTES) return -EINVAL;
            rc=fetch(d);
            if (!rc && copy_to_user(u64_to_user_ptr(b.data),d->out,b.length)) return -EFAULT;
            d->state=rc ? FAULT : EMPTY;
        }
        return rc;
    case MDC_START:
        if (copy_from_user(&mode,arg,sizeof(mode))) return -EFAULT;
        if (!(@VALID_MODE@) || d->state!=LOADED) return -EINVAL;
        rc=launch(d,mode);
        d->state=rc ? FAULT : RUNNING;
        return rc;
    case MDC_WAIT:
        if (copy_from_user(&w,arg,sizeof(w))) return -EFAULT;
        if (d->state!=RUNNING || !w.timeout_ms || w.timeout_ms>60000 || w.status) return -EINVAL;
        rc=wait_frame(d,&w);
        d->state=rc ? FAULT : COMPLETE;
        return copy_to_user(arg,&w,sizeof(w)) ? -EFAULT : rc;
    default: return -ENOTTY;
    }
}
static long frame_ioctl(struct file *file,unsigned cmd,unsigned long arg)
{
    struct frame *d=file->private_data;
    long rc;
    if (mutex_lock_interruptible(&d->lock)) return -ERESTARTSYS;
    rc=command(d,cmd,(void __user *)arg);
    mutex_unlock(&d->lock);
    return rc;
}
static int frame_open(struct inode *inode,struct file *file)
{
    struct frame *d=container_of(file->private_data,struct frame,misc);
    int rc=0;
    mutex_lock(&d->lock);
    if (!d->online) rc=-ENODEV;
    else if (d->opened) rc=-EBUSY;
    else if (d->state==FAULT) rc=-EIO;
    else {
        d->opened=true;
        kref_get(&d->refs);
        file->private_data=d;
    }
    mutex_unlock(&d->lock);
    return rc;
}
static int frame_close(struct inode *inode,struct file *file)
{
    struct frame *d=file->private_data;
    mutex_lock(&d->lock);
    d->opened=false;
    if (d->state==RUNNING) d->state=FAULT;
    else if (d->state!=FAULT) d->state=EMPTY;
    mutex_unlock(&d->lock);
    kref_put(&d->refs,destroy);
    return 0;
}
static const struct file_operations ops={
    .owner=THIS_MODULE, .open=frame_open, .release=frame_close,
    .unlocked_ioctl=frame_ioctl,
#ifdef CONFIG_COMPAT
    .compat_ioctl=compat_ptr_ioctl,
#endif
};
static void release_buffers(struct frame *d,struct device *dev)
{
#ifdef USE_DDR
    if (d->unsafe) {
        dev_err(dev,"Unconfirmed DMA stop. Retaining buffers until reboot.\n");
        return;
    }
    if (d->in) dma_free_coherent(dev,MDC_INPUT_BYTES,d->in,d->src);
    if (d->out) dma_free_coherent(dev,MDC_OUTPUT_BYTES,d->out,d->dst);
#endif
}
static void __iomem *map_resource(struct platform_device *pdev,unsigned index,
                                  resource_size_t start,resource_size_t size)
{
    struct resource *r=platform_get_resource(pdev,IORESOURCE_MEM,index);
    if (!r || r->start!=start || resource_size(r)!=size) return ERR_PTR(-EINVAL);
    return devm_ioremap_resource(&pdev->dev,r);
}
static int frame_probe(struct platform_device *pdev)
{
    struct frame *d;
    struct device *dev=&pdev->dev;
    int rc=-ENOMEM;
    if (!IS_ENABLED(CONFIG_ARM64)) return -EOPNOTSUPP;
    d=kzalloc(sizeof(*d),GFP_KERNEL);
    if (!d) return -ENOMEM;
    kref_init(&d->refs);
    mutex_init(&d->lock);
    d->ctrl=map_resource(pdev,0,0xa0010000,0x10000);
    if (IS_ERR(d->ctrl)) { rc=PTR_ERR(d->ctrl); goto fail; }
    if (readl(d->ctrl+0x30)!=MDC_SIGNATURE) { rc=-ENODEV; goto fail; }
#ifdef MDC_PROFILE_fifo
    d->aux=map_resource(pdev,1,0xa0000000,0x10000);
    d->data=map_resource(pdev,2,0xa0020000,0x10000);
    if (IS_ERR(d->data)) { rc=PTR_ERR(d->data); goto fail; }
#elif defined(MDC_PROFILE_mm)
    d->aux=map_resource(pdev,1,0xa0080000,0x80000);
#elif defined(MDC_PROFILE_cdma)
    d->aux=map_resource(pdev,1,0xa0020000,0x10000);
#endif
    if (IS_ERR(d->aux)) { rc=PTR_ERR(d->aux); goto fail; }
#ifdef MDC_PROFILE_cdma
    rc=reset_cdma(d);
    if (rc) goto fail;
#endif
#ifdef USE_DDR
    rc=dma_set_mask_and_coherent(dev,DMA_BIT_MASK(32));
    if (rc) goto fail;
    d->in=dma_alloc_coherent(dev,MDC_INPUT_BYTES,&d->src,GFP_KERNEL);
    d->out=dma_alloc_coherent(dev,MDC_OUTPUT_BYTES,&d->dst,GFP_KERNEL);
#else
    d->in=kvmalloc(MDC_INPUT_BYTES,GFP_KERNEL);
    d->out=kvmalloc(MDC_OUTPUT_BYTES,GFP_KERNEL);
#endif
    if (!d->in || !d->out) { rc=-ENOMEM; goto fail; }
#ifdef USE_DDR
    /* Both designs expose HPC0_DDR_LOW. A successful 32-bit mask alone
     * does not ensure the complete DMA span lies in that aperture. */
    if ((d->src & 7) || (d->dst & 7) ||
        d->src > 0x80000000ULL - MDC_INPUT_BYTES ||
        d->dst > 0x80000000ULL - MDC_OUTPUT_BYTES) {
        dev_err(dev,"DMA buffers outside aligned low DDR: src=%pad dst=%pad\n",
                &d->src, &d->dst);
        rc=-ERANGE;
        goto fail;
    }
#endif   
    d->misc.minor=MISC_DYNAMIC_MINOR;
    d->misc.name=MDC_DEVICE;
    d->misc.fops=&ops;
    d->misc.parent=dev;
    d->misc.mode=0600;
    d->online=true;
    rc=misc_register(&d->misc);
    if (rc) goto fail;
    platform_set_drvdata(pdev,d);
    return 0;
fail:
    release_buffers(d,dev);
    kref_put(&d->refs,destroy);
    return rc;
}
#if LINUX_VERSION_CODE >= KERNEL_VERSION(6,11,0)
static void frame_remove(struct platform_device *pdev)
#else
static int frame_remove(struct platform_device *pdev)
#endif
{
    struct frame *d=platform_get_drvdata(pdev);
    misc_deregister(&d->misc);
    mutex_lock(&d->lock);
    d->online=false;
    release_buffers(d,&pdev->dev);
    mutex_unlock(&d->lock);
    kref_put(&d->refs,destroy);
#if LINUX_VERSION_CODE < KERNEL_VERSION(6,11,0)
    return 0;
#endif
}
static const struct of_device_id ids[]={{.compatible="mdc,kv260-@ARCH@-frame-v1"},{}};
MODULE_DEVICE_TABLE(of,ids);
static struct platform_driver frame_driver={
    .probe=frame_probe, .remove=frame_remove,
    .driver={.name="mdc_@ARCH@",.of_match_table=ids}
};
module_platform_driver(frame_driver);
MODULE_LICENSE("GPL");
MODULE_DESCRIPTION("MDC KV260 @ARCH@ framed accelerator");
