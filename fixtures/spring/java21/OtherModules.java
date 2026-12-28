import java.io.ByteArrayInputStream;
import java.security.KeyPair;
import java.security.KeyPairGenerator;
import java.security.Security;
import java.sql.SQLException;
import java.sql.Types;
import java.util.List;
import java.util.Map;
import javax.security.auth.callback.Callback;
import javax.security.auth.callback.CallbackHandler;
import javax.security.auth.callback.NameCallback;
import javax.security.auth.callback.PasswordCallback;
import javax.security.sasl.AuthorizeCallback;
import javax.security.sasl.RealmCallback;
import javax.security.sasl.Sasl;
import javax.security.sasl.SaslClient;
import javax.security.sasl.SaslException;
import javax.security.sasl.SaslServer;
import javax.sql.rowset.CachedRowSet;
import javax.sql.rowset.RowSetMetaDataImpl;
import javax.sql.rowset.RowSetProvider;
import javax.xml.crypto.dsig.CanonicalizationMethod;
import javax.xml.crypto.dsig.DigestMethod;
import javax.xml.crypto.dsig.Reference;
import javax.xml.crypto.dsig.SignedInfo;
import javax.xml.crypto.dsig.Transform;
import javax.xml.crypto.dsig.XMLSignature;
import javax.xml.crypto.dsig.XMLSignatureFactory;
import javax.xml.crypto.dsig.dom.DOMSignContext;
import javax.xml.crypto.dsig.dom.DOMValidateContext;
import javax.xml.crypto.dsig.keyinfo.KeyInfoFactory;
import javax.xml.crypto.dsig.spec.C14NMethodParameterSpec;
import javax.xml.crypto.dsig.spec.TransformParameterSpec;
import javax.xml.parsers.DocumentBuilderFactory;
import org.w3c.dom.Document;

/** Small modules of the JDK besides `java.base`: names and passwords (SASL), signed XML and row sets. */
public class OtherModules {
    public static void main(String[] args) throws Exception {
        for (String mechanism : new String[] {"PLAIN", "CRAM-MD5", "DIGEST-MD5"}) signIn(mechanism, "secret");
        signIn("CRAM-MD5", "a wrong word");
        signature(CanonicalizationMethod.EXCLUSIVE);
        signature(CanonicalizationMethod.INCLUSIVE_WITH_COMMENTS);
        rows();
        System.out.println(Security.getProvider("XMLDSig") + ", " + Security.getProvider("SunSASL"));
    }

    private static CallbackHandler handler(String password) {
        return callbacks -> {
            for (Callback each : callbacks) {
                if (each instanceof NameCallback name) name.setName("ana");
                else if (each instanceof PasswordCallback asked) asked.setPassword(password.toCharArray());
                else if (each instanceof AuthorizeCallback asked) asked.setAuthorized(asked.getAuthenticationID().equals("ana"));
                else if (each instanceof RealmCallback realm) realm.setText("here");
            }
        };
    }

    private static void signIn(String mechanism, String password) throws Exception {
        SaslClient client = Sasl.createSaslClient(new String[] {mechanism}, null, "test", "here", Map.of(), handler(password));
        SaslServer server = Sasl.createSaslServer(mechanism, "test", "here", Map.of(), handler("secret"));
        System.out.println(client.getMechanismName() + (client.hasInitialResponse() ? " begins" : " waits"));
        if (server == null) {
            System.out.println(new String(client.evaluateChallenge(new byte[0])).replace('\0', '|'));
            return;
        }
        try {
            byte[] challenge = server.evaluateResponse(new byte[0]);
            while (true) {
                byte[] answer = client.evaluateChallenge(challenge);
                if (server.isComplete()) break;
                challenge = server.evaluateResponse(answer);
                if (client.isComplete()) break;
            }
            System.out.println(client.isComplete() + " " + server.isComplete() + " " + server.getAuthorizationID());
        } catch (SaslException e) {
            System.out.println(e.getMessage());
        }
    }

    private static void signature(String form) throws Exception {
        KeyPairGenerator generator = KeyPairGenerator.getInstance("RSA");
        generator.initialize(2048);
        KeyPair pair = generator.generateKeyPair();
        DocumentBuilderFactory builders = DocumentBuilderFactory.newInstance();
        builders.setNamespaceAware(true);
        Document document = builders.newDocumentBuilder().parse(
            new ByteArrayInputStream("<order xmlns='urn:x'><!-- two --><item n='1'>pen</item></order>".getBytes()));

        XMLSignatureFactory factory = XMLSignatureFactory.getInstance("DOM");
        Reference reference = factory.newReference("", factory.newDigestMethod(DigestMethod.SHA256, null),
            List.of(factory.newTransform(Transform.ENVELOPED, (TransformParameterSpec) null)), null, null);
        SignedInfo info = factory.newSignedInfo(
            factory.newCanonicalizationMethod(form, (C14NMethodParameterSpec) null),
            factory.newSignatureMethod("http://www.w3.org/2001/04/xmldsig-more#rsa-sha256", null), List.of(reference));
        KeyInfoFactory keys = factory.getKeyInfoFactory();
        factory.newXMLSignature(info, keys.newKeyInfo(List.of(keys.newKeyValue(pair.getPublic()))))
            .sign(new DOMSignContext(pair.getPrivate(), document.getDocumentElement()));

        for (String text : new String[] {"pen", "ship"}) {
            document.getDocumentElement().getElementsByTagName("item").item(0).setTextContent(text);
            DOMValidateContext context = new DOMValidateContext(
                pair.getPublic(), document.getElementsByTagNameNS(XMLSignature.XMLNS, "Signature").item(0));
            System.out.println(text + ": the signature " + (factory.unmarshalXMLSignature(context).validate(context) ? "holds" : "does not hold"));
        }
    }

    private static void rows() throws SQLException {
        CachedRowSet rows = RowSetProvider.newFactory().createCachedRowSet();
        RowSetMetaDataImpl about = new RowSetMetaDataImpl();
        about.setColumnCount(2);
        about.setColumnName(1, "ID");
        about.setColumnType(1, Types.INTEGER);
        about.setColumnName(2, "NAME");
        about.setColumnType(2, Types.VARCHAR);
        rows.setMetaData(about);
        for (int i = 0; i < 3; i++) {
            rows.moveToInsertRow();
            rows.updateInt(1, i);
            rows.updateString(2, "row " + i);
            rows.insertRow();
            rows.moveToCurrentRow();
        }
        rows.beforeFirst();
        while (rows.next()) System.out.println(rows.getInt("ID") + " " + rows.getString(2));
    }
}
