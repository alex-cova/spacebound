package fixture.xml;

import javax.xml.XMLConstants;
import javax.xml.transform.Source;
import javax.xml.validation.Schema;
import javax.xml.validation.SchemaFactory;
import org.xml.sax.ErrorHandler;
import org.xml.sax.SAXException;

/** A custom SchemaFactory provider named by a fixture. */
public class CustomSchemaFactory extends SchemaFactory {
    public CustomSchemaFactory() {
    }

    @Override
    public boolean isSchemaLanguageSupported(String schemaLanguage) {
        return XMLConstants.W3C_XML_SCHEMA_NS_URI.equals(schemaLanguage);
    }

    @Override
    public void setErrorHandler(ErrorHandler handler) {
    }

    @Override
    public ErrorHandler getErrorHandler() {
        return null;
    }

    @Override
    public void setResourceResolver(org.w3c.dom.ls.LSResourceResolver resolver) {
    }

    @Override
    public org.w3c.dom.ls.LSResourceResolver getResourceResolver() {
        return null;
    }

    @Override
    public Schema newSchema(Source schema) throws SAXException {
        return null;
    }

    @Override
    public Schema newSchema(java.net.URL schema) throws SAXException {
        return null;
    }

    @Override
    public Schema newSchema(Source[] schemas) throws SAXException {
        return null;
    }

    @Override
    public Schema newSchema() throws SAXException {
        return null;
    }
}
