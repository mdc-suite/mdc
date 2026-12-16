package it.mdc.tool.prototyping;

import java.io.*;
import java.nio.charset.StandardCharsets;
import java.nio.file.*;
import java.util.*;
import java.util.regex.Pattern;

/** KV260 framed interfaces. All frame sizes refer to logical HLS tokens. */
public final class KriaFramePrinter {
    private KriaFramePrinter() {}
    public static boolean selected(Map<String,Object> options) {
        return "ARM".equals(options.get("it.mdc.tool.ipProc"))
            && String.valueOf(options.get("it.mdc.tool.ipTgtPart")).startsWith("xck26")
            && profile(options) != null;
    }
    private static String profile(Map<String,Object> o) {
        Object type = o.get("it.unica.diee.mdc.tilType");
        boolean dma = Boolean.TRUE.equals(o.get("it.mdc.tool.ipEnDma"));
        if ("DIRECT-DDR".equals(type)) return "ddr";
        if ("MEMORY-MAPPED".equals(type)) return dma ? "cdma" : "mm";
        return "STREAM".equals(type) && !dma ? "fifo" : null;
    }
    private static String identifier(Object v) {
        String s = String.valueOf(v);
        if (!s.matches("[a-zA-Z_][a-zA-Z0-9_]*"))
            throw new IllegalArgumentException("Unsupported HDL port name " + s);
        return s;
    }
    private static String read(String path) throws IOException {
        try (InputStream stream = KriaFramePrinter.class.getResourceAsStream("/bundle/kria/"+path)) {
            if (stream == null) throw new IOException("Missing bundle/kria/"+path);
            Scanner sc = new Scanner(stream,"UTF-8").useDelimiter("\\A");
            return sc.hasNext() ? sc.next() : "";
        }
    }
    private static void put(Path root, String file, String text) throws IOException {
        Path p = root.resolve(file);
        Files.createDirectories(p.getParent());
        Files.write(p, text.getBytes(StandardCharsets.UTF_8));
    }
    private static void render(Path root, String src, String dst, Map<String,String> params) throws IOException {
        String s = read(src);
        for (Map.Entry<String,String> entry : params.entrySet())
            s = s.replace("@"+entry.getKey()+"@",entry.getValue());
        if (Pattern.compile("@[A-Z_]+@").matcher(s).find())
            throw new IOException("Unresolved parameter in "+src);
        put(root,dst,s);
    }
    @SuppressWarnings("unchecked")
    public static void write(Path root, CoprocessorSpec spec, Map<String,Object> o) throws IOException {
        String arch = profile(o);
        if (!selected(o)) throw new IllegalArgumentException("Invalid Kria frame profile");
        boolean fifo = arch.equals("fifo"), ddr = arch.equals("ddr");
        String hdl = fifo ? "s_accelerator/hdl/" : "mm_accelerator/hdl/";
        // Avoid mixing controllers when reusing an existing project directory.
        if (!fifo && Files.exists(root.resolve(hdl+(ddr ? "mm_accelerator.v" : "mdc_direct.v"))))
            throw new IOException("Conflicting wrapper in "+hdl+"; use a fresh output directory");
        String core = new String(Files.readAllBytes(root.resolve(hdl+"multi_dataflow.v")), StandardCharsets.UTF_8);
        Map<String,Object> doc = spec.toDocument();
        Map<String,Object> target = (Map<String,Object>)doc.get("target");
        List<Map<String,Object>> ports = (List<Map<String,Object>>)doc.get("ports");
        List<Map<String,Object>> modes = (List<Map<String,Object>>)doc.get("modes");
        if (ports.size()!=2 || modes.isEmpty())
            throw new IllegalArgumentException("KV260 "+arch+" requires one input, one output and assigned mode IDs");
        boolean selector = Boolean.TRUE.equals(modes.get(0).get("selector_used"));
        if (selector && !Pattern.compile("\\bID\\b").matcher(core).find())
            throw new IllegalArgumentException("Missing physical ID selector");
        if (modes.size()>1 && !selector)
            throw new IllegalArgumentException("Multiple modes require a physical ID selector");
        StringJoiner table = new StringJoiner(",\n    ");
        StringJoiner valid = new StringJoiner(" || ");
        StringJoiner known = new StringJoiner(", ");
        StringJoiner mask = new StringJoiner(", ");
        StringJoiner rtlValid = new StringJoiner(" || ");
        for (Map<String,Object> mode : modes) {
            List<?> active = (List<?>)mode.get("active_port_ids");
            if ((active==null && modes.size()>1) || (active!=null && active.size()!=2))
                throw new IllegalArgumentException("Every selected mode must use the same physical pair");
            String name = mode.get("name").toString();
            if (!name.matches("[A-Za-z0-9_.-]+")) throw new IllegalArgumentException("Invalid mode name "+name);
            String id = mode.get("id").toString();
            table.add("{"+id+"u, \""+name+"\"}");
            valid.add("(mode=="+id+"u)");
            known.add(active==null ? "0u" : "1u");
            mask.add("3u");
            rtlValid.add("wdata[31:24]==8'd"+id);
        }
        Map<String,String> p = new LinkedHashMap<>();
        p.put("ARCH",arch);
        p.put("MODE_COUNT",""+modes.size());
        p.put("MODE_TABLE",table.toString());
        p.put("VALID_MODE",valid.toString());
        p.put("RTL_VALID",rtlValid.toString());
        p.put("KNOWN",known.toString());
        p.put("MASK",mask.toString());
        p.put("MODE_NAME",modes.get(0).get("name").toString());
        p.put("MODE_HEX",String.format(Locale.ROOT,"%02x",modes.get(0).get("id")));
        p.put("ID_PORT",selector ? ".ID(mode)," : "");
        p.put("PART",target.get("part").toString());
        p.put("BOARD",target.get("board_part").toString());
        if (!p.get("PART").matches("[A-Za-z0-9_.-]+") || !p.get("BOARD").matches("[A-Za-z0-9_.:-]+"))
            throw new IllegalArgumentException("Invalid KV260 target");
        int capacity = 0;
        for (Map<String,Object> port : ports) {
            boolean input = "input".equals(port.get("direction"));
            String side = input ? "IN" : "OUT";
            String id = identifier(port.get("name"));
            int bits = (Integer)port.get("token_bits");
            XdfFrameCounts counts = (XdfFrameCounts)o.get(XdfFrameCounts.KEY);
            if (counts == null) throw new IllegalArgumentException("Missing XDF frame metadata");
            int n = counts.count(input);
            if (bits<8 || (bits & (bits-1))!=0)
                throw new IllegalArgumentException("Packed KV260 ports require 8, 16, 32, 64 or 128 bits");
            long bytes = (long)n*bits/8;
            if (bytes%8!=0 || bytes > (ddr || fifo ? 8388608 : 262144))
                throw new IllegalArgumentException(id+": frame must contain whole AXI64 words within the selected capacity");
            if (!Pattern.compile("\\[\\s*"+(bits-1)+"\\s*:\\s*0\\s*\\]\\s*"+id+"_data\\b").matcher(core).find())
                throw new IllegalArgumentException("Expected "+bits+"-bit HLS port "+id+"_data");
            for (String pin : new String[]{id+"_data",id+"_full_n",id+"_write","ap_clk","ap_rst"})
                if (!Pattern.compile("\\b"+pin+"\\b").matcher(core).find())
                    throw new IllegalArgumentException("Expected HLS FIFO boundary signal "+pin);
            capacity = Math.max(capacity,(int)bytes);
            p.put(side,id);
            p.put(side+"_BITS",""+bits);
            p.put(side+"_BYTES",""+(bits/8));
            p.put(side+"_TOKENS",""+n);
            p.put(side+"_WORDS",""+(bytes/8));
            port.remove("axis_interface");
            port.put("transport_bits",64);
            port.put("bytes_per_token",bits/8);
            port.put("packing","contiguous_little_endian");
            port.put("frame_tokens",n);
            port.put("frame_bytes",bytes);
        }
        p.put("CAPACITY",""+capacity);
        int packet = Math.min(1024,Integer.parseInt(p.get("OUT_WORDS")));
        while (Integer.parseInt(p.get("OUT_WORDS"))%packet!=0) --packet;
        p.put("PACKET",""+packet);
        target.put("profile","kv260-"+arch+"-v1");
        target.put("coupling",o.get("it.unica.diee.mdc.tilType"));
        target.put("intended_runtime","linux-mdc-frame");
        Map<String,Object> plan = new LinkedHashMap<>();
        plan.put("architecture",arch);
        plan.put("control_base","0xA0010000");
        plan.put("data_bits",64);
        plan.put("mode_id_lsb",24);
        plan.put("clock_mhz_default",100);
        if (fifo) {
            plan.put("fifo_control_base","0xA0000000");
            plan.put("fifo_data_base","0xA0020000");
            plan.put("fifo_depth",2048);
            plan.put("rx_packet_words",packet);
            plan.put("packet_words_register",4);
        } else if (ddr) {
            plan.put("input_pointer_offset",16);
            plan.put("output_pointer_offset",28);
            plan.put("master_address_bits",40);
        } else {
            plan.put("memory_base","0xA0080000");
            plan.put("output_offset",262144);
            plan.put("bank_bytes",262144);
            plan.put("input_count_minus_one_offset",4);
            plan.put("output_count_minus_one_offset",8);
            if ("cdma".equals(arch)) plan.put("cdma_base","0xA0020000");
        }
        doc.keySet().retainAll(Arrays.asList("network","target","ports","modes","metadata_status","deployment_ready"));
        doc.put("schema_version",3);
        doc.put("hardware_plan",plan);
        Map<String,Object> linux = new LinkedHashMap<>();
        linux.put("device","/dev/mdc_"+arch+"0");
        linux.put("abi_version",8);
        linux.put("buffer_bytes",capacity);
        doc.put("linux",linux);
        java.util.zip.CRC32 crc = new java.util.zip.CRC32();
        crc.update(CoprocessorSpec.encode(doc).getBytes(StandardCharsets.UTF_8));
        p.put("SIGNATURE",String.format(Locale.ROOT,"%08x",crc.getValue()));
        plan.put("signature","0x"+p.get("SIGNATURE"));
        plan.put("signature_offset",48);
        String json = CoprocessorSpec.encode(doc);
        Files.deleteIfExists(root.resolve("scripts/packaged_ip_kv260.path"));
        if (ddr) Files.deleteIfExists(root.resolve("build/packaged_ip.path"));
        render(root,"rtl/mdc_frame.v",hdl+"mdc_frame.v",p);
        String[] files = fifo ? new String[]{"s_accelerator.v","config_fifo.v","counter.v"}
            : ddr ? new String[]{"mdc_direct.v"}
            : new String[]{"config_regs.v","mm_accelerator.v","axi_full_ipif.v","mdc_sdp.v"};
        for (String f : files)
            render(root,"rtl/"+f,hdl+("config_fifo.v".equals(f) ? "config_regs.v" : f),p);
        for (String f : new String[]{"generate_ip.tcl","generate_top.tcl","mdc_common.tcl","build_all.tcl","accelerator_config.tcl"})
            render(root,arch+"/"+f,"scripts/"+f,p);
        for (String f : new String[]{"Makefile","driver/Makefile","driver/mdc_frame.c","include/mdc_config.h",
                "include/mdc_test_config.h","include/mdc_user.h","include/mdc_uapi.h","userspace/mdc_test.c",
                "userspace/mdc_probe.c","userspace/mdc_run.c","README.md"})
            render(root,"linux/"+f,"linux/"+f,p);
        render(root,arch+"/pl_mdc.dts","linux/device-tree/pl_mdc.dts",p);
        put(root,"linux/software.json",CoprocessorSpec.encode(linux));
        put(root,"linux/accelerator.json",json);
        put(root,"accelerator.json",json);
    }
}
