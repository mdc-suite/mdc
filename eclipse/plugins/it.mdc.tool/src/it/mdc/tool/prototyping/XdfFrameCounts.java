package it.mdc.tool.prototyping;

import java.io.InputStream;
import javax.xml.parsers.DocumentBuilderFactory;
import org.w3c.dom.Element;
import org.w3c.dom.Node;

/** Physical input/output pair of the fixed-frame KV260 generators.
 * Read original XDF because ORCC copying can drop custom port attributes. */
public final class XdfFrameCounts {
    public static final String KEY = "mdc.internal.xdfFrameCounts";
    private final int input, output;
    private XdfFrameCounts(int in, int out) { input = in; output = out; }
    public int count(boolean isInput) { return isInput ? input : output; }

    public static XdfFrameCounts read(InputStream stream) throws Exception {
        DocumentBuilderFactory f = DocumentBuilderFactory.newInstance();
        f.setFeature("http://apache.org/xml/features/disallow-doctype-decl", true);
        f.setFeature("http://xml.org/sax/features/external-general-entities", false);
        f.setFeature("http://xml.org/sax/features/external-parameter-entities", false);
        f.setXIncludeAware(false);
        f.setExpandEntityReferences(false);
        Element root = f.newDocumentBuilder().parse(stream).getDocumentElement();
        if (!"XDF".equals(root.getTagName())) throw new IllegalArgumentException("Expected XDF root");
        int in = 0, out = 0;
        for (Node node = root.getFirstChild(); node != null; node = node.getNextSibling()) {
            if (!(node instanceof Element) || !"Port".equals(node.getNodeName())) continue;
            Element port = (Element)node;
            String name = port.getAttribute("name");
            int count = 0;
            for (Node a = port.getFirstChild(); a != null; a = a.getNextSibling()) {
                if (!(a instanceof Element) || !"Attribute".equals(a.getNodeName())) continue;
                Element attr = (Element)a;
                if (!"tokens_per_frame".equals(attr.getAttribute("name"))) continue;
                String value = attr.getAttribute("value").trim();
                if (count != 0 || !value.matches("[1-9][0-9]{0,8}"))
                    throw new IllegalArgumentException("Invalid or duplicate tokens_per_frame on "+name);
                count = Integer.parseInt(value);
            }
            if (count == 0) throw new IllegalArgumentException(
                "Missing tokens_per_frame on "+name+". Regenerate this XDF with PICEA frame metadata.");
            String kind = port.getAttribute("kind");
            if ("Input".equals(kind) && in == 0) in = count;
            else if ("Output".equals(kind) && out == 0) out = count;
            else throw new IllegalArgumentException("Expected one Input and one Output port per XDF");
        }
        if (in == 0 || out == 0) throw new IllegalArgumentException("Incomplete XDF port pair");
        return new XdfFrameCounts(in,out);
    }

    public XdfFrameCounts requireSame(XdfFrameCounts other) {
        if (input != other.input || output != other.output)
            throw new IllegalArgumentException("Different frame counts across modes require separate fixed-frame builds");
        return this;
    }
}
