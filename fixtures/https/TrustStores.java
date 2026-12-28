import java.io.IOException;
import java.io.InputStream;
import java.net.HttpURLConnection;
import java.net.URI;
import java.net.http.HttpClient;
import java.net.http.HttpRequest;
import java.net.http.HttpResponse.BodyHandlers;
import java.nio.file.Files;
import java.nio.file.Path;
import java.security.KeyStore;
import java.security.cert.CertificateException;
import java.security.cert.X509Certificate;
import java.util.Collections;
import java.util.HashMap;
import java.util.Map;
import javax.net.ssl.HttpsURLConnection;
import javax.net.ssl.SSLContext;
import javax.net.ssl.SSLException;
import javax.net.ssl.SSLParameters;
import javax.net.ssl.SSLSocket;
import javax.net.ssl.TrustManager;
import javax.net.ssl.TrustManagerFactory;
import javax.net.ssl.X509ExtendedTrustManager;
import javax.net.ssl.X509TrustManager;

/** Clients that trust the certificates of a store of their own. The argument is the file with the ports of Server.java. */
public class TrustStores {
    static final Map<String, Integer> PORTS = new HashMap<>();

    public static void main(String[] args) throws Exception {
        Path ports = Path.of(args[0]);
        for (String line : Files.readAllLines(ports)) {
            int equals = line.indexOf('=');
            PORTS.put(line.substring(0, equals), Integer.parseInt(line.substring(equals + 1)));
        }
        KeyStore store = KeyStore.getInstance("PKCS12");
        try (InputStream in = Files.newInputStream(ports.resolveSibling("keys").resolve("trust.p12"))) {
            store.load(in, "password".toCharArray());
        }
        System.out.println(Collections.list(store.aliases()) + " " + TrustManagerFactory.getDefaultAlgorithm());
        for (String algorithm : new String[] {"PKIX", "X509", "SunX509"}) {
            TrustManagerFactory factory = TrustManagerFactory.getInstance(algorithm);
            factory.init(store);
            clients(algorithm, factory.getTrustManagers());
        }
        // Trusts nothing.
        KeyStore empty = KeyStore.getInstance(KeyStore.getDefaultType());
        empty.load(null, null);
        TrustManagerFactory none = TrustManagerFactory.getInstance("SunX509");
        none.init(empty);
        clients("empty", none.getTrustManagers());
        // The certificates that the platform trusts, with those of this test.
        TrustManagerFactory platform = TrustManagerFactory.getInstance(TrustManagerFactory.getDefaultAlgorithm());
        platform.init((KeyStore) null);
        clients("platform", platform.getTrustManagers());
        try {
            TrustManagerFactory.getInstance("PKIX").getTrustManagers();
        } catch (IllegalStateException e) {
            System.out.println(e);
        }
    }

    static void clients(String what, TrustManager[] managers) throws Exception {
        X509TrustManager manager = (X509TrustManager) managers[0];
        System.out.println(what + " " + managers.length + " " + (manager instanceof X509ExtendedTrustManager)
                + (what.equals("platform") ? "" : " " + manager.getAcceptedIssuers().length));
        SSLContext context = SSLContext.getInstance("TLS");
        context.init(null, managers, null);
        HttpClient client = HttpClient.newBuilder().sslContext(context).build();
        for (String server : new String[] {"trusted", "other", "expired", "untrusted"}) {
            URI uri = URI.create("https://localhost:" + PORTS.get(server) + "/hello");
            try {
                System.out.println(server + ": " + client.send(HttpRequest.newBuilder(uri).build(), BodyHandlers.ofString()).body());
            } catch (SSLException e) {
                failed(server, e);
            }
            try {
                HttpsURLConnection connection = (HttpsURLConnection) uri.toURL().openConnection();
                connection.setSSLSocketFactory(context.getSocketFactory());
                try (InputStream in = connection.getInputStream()) {
                    System.out.println(server + ": " + new String(in.readAllBytes()));
                }
            } catch (SSLException e) {
                failed(server, e);
            }
        }
        // The manager alone, with the chain of the server. It asks no name.
        try (SSLSocket socket = (SSLSocket) context.getSocketFactory().createSocket("localhost", PORTS.get("trusted"))) {
            socket.startHandshake();
            X509Certificate[] chain = (X509Certificate[]) socket.getSession().getPeerCertificates();
            manager.checkServerTrusted(chain, "UNKNOWN");
            System.out.println("checked " + chain[0].getSubjectX500Principal());
            manager.checkServerTrusted(new X509Certificate[0], "UNKNOWN");
        } catch (IOException | CertificateException | IllegalArgumentException e) {
            failed("alone", e);
        }
    }

    /** Newer versions of the JDK put the name of an alert before the message. */
    static void failed(String what, Exception e) {
        Throwable cause = e;
        while (cause.getCause() != null) cause = cause.getCause();
        System.out.println(what + ": " + e.toString().replaceFirst(": \\([a-z_]+\\) ", ": ").replaceFirst(": NotAfter: .*", "") + " " + cause.getClass().getName());
    }
}
