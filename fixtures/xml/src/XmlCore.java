import java.io.*;
import java.util.*;
import javax.xml.XMLConstants;
import javax.xml.parsers.*;
import javax.xml.stream.*;
import javax.xml.validation.*;
import javax.xml.transform.*;
import javax.xml.transform.dom.*;
import javax.xml.transform.stream.*;
import javax.xml.xpath.*;
import org.w3c.dom.*;
import org.xml.sax.*;
import org.xml.sax.helpers.*;
import fixture.xml.CustomSchemaFactory;

/** JAXP: DOM, SAX, XPath, StAX and identity transformation over the JDK's own xml classes. */
public class XmlCore {
    static final String DOC =
            "<shop id=\"7\"><book isbn=\"a1\" price=\"10\"><title>Alpha</title><tag>x</tag><tag>y</tag></book>"
            + "<book isbn=\"b2\" price=\"25\"><title>Beta</title><tag>z</tag></book>"
            + "<note>text &amp; more</note></shop>";

    static String text(Node n) {
        return n == null ? "-" : n.getTextContent().trim();
    }

    static void dom() throws Exception {
        DocumentBuilderFactory f = DocumentBuilderFactory.newInstance();
        f.setNamespaceAware(true);
        DocumentBuilder b = f.newDocumentBuilder();
        Document d = b.parse(new InputSource(new StringReader(DOC)));
        Element root = d.getDocumentElement();
        System.out.println(root.getTagName() + " " + root.getAttribute("id")
                + " " + root.hasAttribute("none") + " " + d.getElementsByTagName("book").getLength());
        NodeList books = d.getElementsByTagName("book");
        for (int i = 0; i < books.getLength(); i++) {
            Element e = (Element) books.item(i);
            System.out.println(e.getAttribute("isbn") + " " + e.getAttribute("price")
                    + " " + text(e.getElementsByTagName("title").item(0))
                    + " " + e.getElementsByTagName("tag").getLength());
        }
        Element note = (Element) d.getElementsByTagName("note").item(0);
        System.out.println(note.getFirstChild().getNodeType() + " " + text(note)
                + " " + d.getElementsByTagName("missing").getLength());
        try {
            b.parse(new InputSource(new StringReader("<r><x></r>")));
        } catch (SAXParseException e) {
            System.out.println("parse-error:" + e.getLineNumber() + " " + e.getColumnNumber()
                    + " " + (e.getMessage() != null && e.getMessage().contains("must be terminated")));
        }
    }

    static void sax() throws Exception {
        SAXParserFactory f = SAXParserFactory.newInstance();
        f.setNamespaceAware(true);
        SAXParser p = f.newSAXParser();
        List<String> events = new ArrayList<>();
        p.parse(new InputSource(new StringReader(DOC)), new DefaultHandler() {
            @Override public void startElement(String uri, String local, String qname, Attributes a) {
                events.add("+" + local + (a.getLength() > 0 ? ":" + a.getLength() : ""));
            }
            @Override public void endElement(String uri, String local, String qname) {
                events.add("-" + local);
            }
            @Override public void characters(char[] c, int start, int len) {
                String s = new String(c, start, len).trim();
                if (!s.isEmpty()) events.add("=" + s);
            }
        });
        System.out.println(events);
        System.out.println(p.isNamespaceAware() + " " + p.getProperty("jdk.xml.entityExpansionLimit"));
    }

    static void xpath() throws Exception {
        Document d = DocumentBuilderFactory.newInstance().newDocumentBuilder()
                .parse(new InputSource(new StringReader(DOC)));
        XPath xp = XPathFactory.newInstance().newXPath();
        System.out.println(xp.evaluate("count(//book)", d) + " " + xp.evaluate("string(/shop/@id)", d)
                + " " + xp.evaluate("sum(//book/@price)", d));
        NodeList titles = (NodeList) xp.evaluate("//book/title", d, XPathConstants.NODESET);
        System.out.println(titles.getLength() + " " + text(titles.item(0)) + " " + text(titles.item(1)));
        System.out.println(xp.evaluate("//book[price>15]/@isbn", d));
        System.out.println(xp.evaluate("//book[1]/tag[2]", d));
        try {
            xp.evaluate("//book[", d);
        } catch (XPathExpressionException e) {
            System.out.println("xpath-error:" + e.getClass().getSimpleName()
                    + " " + (e.getCause() != null));
        }
    }

    static void transform() throws Exception {
        Document d = DocumentBuilderFactory.newInstance().newDocumentBuilder()
                .parse(new InputSource(new StringReader(DOC)));
        Transformer t = TransformerFactory.newInstance().newTransformer();
        t.setOutputProperty(OutputKeys.OMIT_XML_DECLARATION, "yes");
        StringWriter out = new StringWriter();
        t.transform(new DOMSource(d), new StreamResult(out));
        String xml = out.toString();
        System.out.println(xml);
        System.out.println(xml.contains("<shop") && xml.contains("Alpha") && xml.contains("&amp;"));
    }

    static void stax() throws Exception {
        XMLInputFactory f = XMLInputFactory.newInstance();
        XMLStreamReader r = f.createXMLStreamReader(new StringReader(DOC));
        List<String> parts = new ArrayList<>();
        while (r.hasNext()) {
            int event = r.next();
            if (event == XMLStreamConstants.START_ELEMENT) parts.add("<" + r.getLocalName());
            if (event == XMLStreamConstants.CHARACTERS && !r.getText().trim().isEmpty()) parts.add(r.getText().trim());
            if (event == XMLStreamConstants.END_ELEMENT) parts.add(">");
        }
        r.close();
        System.out.println(parts);
        StringWriter out = new StringWriter();
        XMLOutputFactory of = XMLOutputFactory.newInstance();
        XMLStreamWriter w = of.createXMLStreamWriter(out);
        w.writeStartDocument();
        w.writeStartElement("r");
        w.writeAttribute("k", "v");
        w.writeCharacters("hello");
        w.writeEndElement();
        w.writeEndDocument();
        w.close();
        System.out.println(out.toString());
        XMLEventReader er = f.createXMLEventReader(new StringReader("<a><b/></a>"));
        int starts = 0;
        while (er.hasNext()) {
            if (er.nextEvent().isStartElement()) starts++;
        }
        er.close();
        System.out.println("events:" + starts);
    }

    static void validation() throws Exception {
        String schemaText = "<xs:schema xmlns:xs='http://www.w3.org/2001/XMLSchema'>"
                + "<xs:element name='n'><xs:complexType><xs:sequence>"
                + "<xs:element name='v' type='xs:int'/></xs:sequence></xs:complexType></xs:element></xs:schema>";
        String good = "<n><v>42</v></n>";
        String bad = "<n><v>x</v></n>";
        SchemaFactory factory = SchemaFactory.newInstance(XMLConstants.W3C_XML_SCHEMA_NS_URI);
        Schema schema = factory.newSchema(new StreamSource(new StringReader(schemaText)));
        Validator validator = schema.newValidator();
        validator.validate(new StreamSource(new StringReader(good)));
        System.out.println("validation good");
        try {
            validator.validate(new StreamSource(new StringReader(bad)));
            System.out.println("validation bad accepted");
        } catch (SAXException e) {
            System.out.println("validation bad rejected " + (e.getMessage() != null));
        }
        DocumentBuilderFactory dbf = DocumentBuilderFactory.newInstance();
        dbf.setNamespaceAware(true);
        dbf.setSchema(schema);
        Document d = dbf.newDocumentBuilder().parse(new InputSource(new StringReader(good)));
        System.out.println("validation dom " + d.getDocumentElement().getTagName());
        try {
            dbf.newDocumentBuilder().parse(new InputSource(new StringReader(bad)));
            System.out.println("validation dom bad accepted");
        } catch (SAXException e) {
            System.out.println("validation dom bad rejected " + (e.getMessage() != null));
        }
        CustomSchemaFactory direct = new CustomSchemaFactory();
        try {
            SchemaFactory custom = SchemaFactory.newInstance(XMLConstants.W3C_XML_SCHEMA_NS_URI,
                    CustomSchemaFactory.class.getName(), null);
            System.out.println("provider " + custom.getClass().getSimpleName() + " "
                    + (direct instanceof CustomSchemaFactory) + " "
                    + custom.isSchemaLanguageSupported(XMLConstants.W3C_XML_SCHEMA_NS_URI));
        } catch (Throwable e) {
            System.out.println("provider " + e.getClass().getName() + " " + e.getMessage());
        }
    }

    public static void main(String[] args) throws Exception {
        dom();
        sax();
        xpath();
        transform();
        stax();
        validation();
    }
}
