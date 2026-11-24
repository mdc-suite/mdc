package it.mdc.tool.prototyping;

import java.io.InputStream;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.HashSet;
import java.util.LinkedHashMap;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Map;
import java.util.Set;
import net.sf.orcc.df.Network;
import net.sf.orcc.df.Port;
import javax.xml.parsers.DocumentBuilderFactory;
import org.w3c.dom.Document;
import org.w3c.dom.Element;
import org.w3c.dom.Node;
import org.w3c.dom.NodeList;

/**
 * Recovers per-mode external-port membership from a PICEA premerged XDF.
 *
 * <p>Each XDF top-level Port may carry the String attribute
 * {@code mdc.port_modes="mode_a,mode_b"}. This class only applies to the
 * premerged MDC path. Absence of all attributes is an unknown state, not
 * evidence that every port is active in every mode.
 *
 * <p>Port indices are taken exclusively from the existing CoprocessorSpec
 * PortSpec objects, which follow the canonical KV260 wrapper/DMA ordering.
 */
public final class PremergedPortMembership {
    private static final String ATTRIBUTE = "mdc.port_modes";

    private PremergedPortMembership() {}

    private static void collect(List<Port> dfPorts, String direction,
                                Map<String, Set<String>> membership) {
        for (Port port : dfPorts) {
            if (!port.hasAttribute(ATTRIBUTE)) continue;
            String value = port.getAttribute(ATTRIBUTE).getStringValue();
            if (value == null || value.trim().isEmpty()) {
                throw new IllegalArgumentException("Empty " + ATTRIBUTE
                    + " on " + direction + " port " + port.getName());
            }
            String id = direction + ":" + port.getName();
            Set<String> modes = new LinkedHashSet<>();
            for (String rawMode : value.split(",", -1)) {
                String mode = rawMode.trim();
                if (mode.isEmpty() || !modes.add(mode)) {
                    throw new IllegalArgumentException("Empty/duplicate mode on " + id);
                }
            }
            if (membership.put(id, modes) != null) {
                throw new IllegalArgumentException("Duplicate top-level port " + id);
            }
        }
    }

    /**
     * Restores raw XDF port attributes onto the physical MDC network.
     * This avoids relying on ORCC's intermediate network-copy operations
     * preserving unknown user-defined Port attributes. Call only when the
     * MDC premerged-network flag is enabled.
     */
    public static void restoreFromXdf(InputStream xdf, Network network)
            throws Exception {
        DocumentBuilderFactory factory = DocumentBuilderFactory.newInstance();
        factory.setFeature("http://apache.org/xml/features/disallow-doctype-decl", true);
        factory.setFeature("http://xml.org/sax/features/external-general-entities", false);
        factory.setFeature("http://xml.org/sax/features/external-parameter-entities", false);
        factory.setXIncludeAware(false);
        factory.setExpandEntityReferences(false);
        Document doc = factory.newDocumentBuilder().parse(xdf);
        Element root = doc.getDocumentElement();
        if (!"XDF".equals(root.getTagName()))
            throw new IllegalArgumentException("Expected XDF root element");
        NodeList children = root.getChildNodes();
        for (int i = 0; i < children.getLength(); ++i) {
            Node node = children.item(i);
            if (!(node instanceof Element)) continue;
            Element element = (Element) node;
            if (!"Port".equals(element.getTagName())) continue;
            String kind = element.getAttribute("kind");
            String name = element.getAttribute("name");
            List<Port> ports;
            if ("Input".equals(kind)) ports = network.getInputs();
            else if ("Output".equals(kind)) ports = network.getOutputs();
            else throw new IllegalArgumentException("Invalid XDF Port kind " + kind);
            String value = null;
            NodeList contents = element.getChildNodes();
            for (int j = 0; j < contents.getLength(); ++j) {
                Node child = contents.item(j);
                if (!(child instanceof Element)) continue;
                Element attr = (Element) child;
                if (!"Attribute".equals(attr.getTagName()) ||
                    !ATTRIBUTE.equals(attr.getAttribute("name"))) continue;
                if (value != null)
                    throw new IllegalArgumentException("Duplicate " + ATTRIBUTE
                        + " for port " + name);
                value = attr.getAttribute("value");
            }
            if (value == null) continue; // Ordinary XDF: no metadata.
            boolean found = false;
            for (Port port : ports) {
                if (port.getName().equals(name)) {
                    port.setAttribute(ATTRIBUTE, value);
                    found = true;
                    break;
                }
            }
            if (!found) throw new IllegalArgumentException(
                "XDF membership port not present in merged network: " + kind
                    + ":" + name);
        }
    }

    /** Mutates {@code modes} only if the XDF supplies port membership. */
    public static void apply(Network network,
            List<CoprocessorSpec.PortSpec> ports,
            List<CoprocessorSpec.ModeSpec> modes) {
        Map<String, Set<String>> membership = new LinkedHashMap<>();
        collect(network.getInputs(), "input", membership);
        collect(network.getOutputs(), "output", membership);
        if (membership.isEmpty()) return; // Legacy XDF: preserve unknown membership.

        // All *physical* ports must be accounted for once metadata is present.
        if (membership.size() != ports.size()) {
            throw new IllegalArgumentException("Incomplete PICEA port membership: "
                + membership.size() + " of " + ports.size()
                + " physical ports have " + ATTRIBUTE);
        }
        Map<String, CoprocessorSpec.PortSpec> physical = new HashMap<>();
        for (CoprocessorSpec.PortSpec p : ports) {
            String key = p.direction + ":" + p.name;
            if (physical.put(key, p) != null || !membership.containsKey(key)) {
                throw new IllegalArgumentException("Membership port does not match "
                    + "canonical wrapper: " + key);
            }
        }
        for (String key : membership.keySet()) {
            if (!physical.containsKey(key)) {
                throw new IllegalArgumentException("XDF membership references unknown "
                    + "physical port " + key);
            }
        }
        if (modes.isEmpty()) {
            throw new IllegalArgumentException("PICEA port membership is present "
                + "but MDC recovered no configuration identities");
        }

        Set<String> modeNames = new HashSet<>();
        for (CoprocessorSpec.ModeSpec mode : modes) {
            if (!modeNames.add(mode.name)) {
                throw new IllegalArgumentException("Duplicate mode: " + mode.name);
            }
        }
        for (Map.Entry<String, Set<String>> entry : membership.entrySet()) {
            for (String mode : entry.getValue()) {
                if (!modeNames.contains(mode)) {
                    throw new IllegalArgumentException("Port " + entry.getKey()
                        + " references unknown MDC mode '" + mode + "'");
                }
            }
        }

        // Build activePortIds from the canonical PortSpec IDs, never from raw
        // XDF port order or a guessed per-mode port count.
        List<CoprocessorSpec.ModeSpec> updated = new ArrayList<>();
        for (CoprocessorSpec.ModeSpec mode : modes) {
            List<String> active = new ArrayList<>();
            for (CoprocessorSpec.PortSpec p : ports) {
                if (membership.get(p.direction + ":" + p.name)
                              .contains(mode.name)) {
                    active.add(p.id());
                }
            }
            updated.add(new CoprocessorSpec.ModeSpec(mode.id, mode.name,
                active, "picea-xdf-port-membership"));
        }
        modes.clear();
        modes.addAll(updated);
    }
}
