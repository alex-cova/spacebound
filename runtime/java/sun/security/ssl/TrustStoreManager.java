package sun.security.ssl;

import java.io.BufferedInputStream;
import java.io.File;
import java.io.FileInputStream;
import java.io.InputStream;
import java.security.KeyStore;
import java.security.cert.CertificateFactory;
import java.security.cert.X509Certificate;
import java.util.Collections;
import java.util.LinkedHashSet;
import java.util.Set;

import jdk.internal.util.StaticProperty;
import sun.security.action.GetPropertyAction;

/**
 * The certificates that a trust manager without a store of the program trusts:
 * those of the <code>cacerts</code> of the JDK that built the program, which
 * the program holds, and those of the file that <code>SSL_CERT_FILE</code> names.
 */
final class TrustStoreManager {
    private static KeyStore store;
    private static Set<X509Certificate> certificates;

    private TrustStoreManager() {}

    public static synchronized Set<X509Certificate> getTrustedCerts() throws Exception {
        if (certificates == null) certificates = read();
        return certificates;
    }

    public static synchronized KeyStore getTrustedKeyStore() throws Exception {
        if (store == null) {
            KeyStore made = KeyStore.getInstance("PKCS12");
            made.load(null, null);
            int number = 0;
            for (X509Certificate certificate : getTrustedCerts()) made.setCertificateEntry("system " + number++, certificate);
            store = made;
        }
        return store;
    }

    private static Set<X509Certificate> read() throws Exception {
        String name = GetPropertyAction.privilegedGetProperty("javax.net.ssl.trustStore");
        if (name != null) {
            return ofStore(name, GetPropertyAction.privilegedGetProperty("javax.net.ssl.trustStoreType", KeyStore.getDefaultType()),
                    GetPropertyAction.privilegedGetProperty("javax.net.ssl.trustStorePassword", ""));
        }
        Set<X509Certificate> all = new LinkedHashSet<>(
                ofStore(StaticProperty.javaHome() + "/lib/security/cacerts", "PKCS12", ""));
        String more = System.getenv("SSL_CERT_FILE");
        if (more != null) add(new File(more), all);
        return Collections.unmodifiableSet(all);
    }

    private static void add(File file, Set<X509Certificate> all) throws Exception {
        if (!file.canRead()) return;
        CertificateFactory factory = CertificateFactory.getInstance("X.509");
        try (InputStream in = new BufferedInputStream(new FileInputStream(file))) {
            while (true) {
                in.mark(1);
                if (in.read() < 0) return;
                in.reset();
                try {
                    all.add((X509Certificate) factory.generateCertificate(in));
                } catch (java.security.cert.CertificateException e) {
                    // One that Java cannot read, or text after the last one.
                    if (in.available() == 0) return;
                }
            }
        }
    }

    /** As the JDK does it: a file that is missing leaves nothing to trust. */
    private static Set<X509Certificate> ofStore(String name, String type, String password) throws Exception {
        File file = new File(name);
        if (name.equals("NONE") || !file.canRead()) return Collections.emptySet();
        KeyStore named = KeyStore.getInstance(type);
        try (InputStream in = new FileInputStream(file)) {
            named.load(in, password.isEmpty() ? null : password.toCharArray());
        }
        Set<X509Certificate> all = new LinkedHashSet<>();
        for (String alias : Collections.list(named.aliases())) {
            java.security.cert.Certificate certificate = named.getCertificate(alias);
            if (named.isCertificateEntry(alias) && certificate instanceof X509Certificate) all.add((X509Certificate) certificate);
        }
        return Collections.unmodifiableSet(all);
    }
}
