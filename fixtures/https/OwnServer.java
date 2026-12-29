import java.io.InputStream;
import java.net.InetAddress;
import java.nio.ByteBuffer;
import java.nio.file.Files;
import java.nio.file.Path;
import java.security.KeyStore;
import java.security.cert.X509Certificate;
import javax.net.ssl.KeyManagerFactory;
import javax.net.ssl.SSLContext;
import javax.net.ssl.SSLEngine;
import javax.net.ssl.SSLEngineResult.HandshakeStatus;
import javax.net.ssl.SSLException;
import javax.net.ssl.SSLServerSocket;
import javax.net.ssl.SSLSocket;
import javax.net.ssl.TrustManagerFactory;

/**
 * What only the program's side of TLS needs: servers, certificates of clients, both versions of the
 * protocol, an engine with its tasks, and the properties that name stores. The argument is the file with
 * the ports of Server.java, which the keys lie beside.
 */
public class OwnServer {
    static Path keys;

    public static void main(String[] args) throws Exception {
        keys = Path.of(args[0]).resolveSibling("keys");
        for (String protocol : new String[] {"TLSv1.2", "TLSv1.3"}) {
            for (boolean certificate : new boolean[] {true, false}) {
                sockets(protocol, certificate);
            }
            engines(protocol);
        }
        properties();
    }

    static KeyStore store(String name) throws Exception {
        KeyStore store = KeyStore.getInstance("PKCS12");
        try (InputStream in = Files.newInputStream(keys.resolve(name + ".p12"))) {
            store.load(in, "password".toCharArray());
        }
        return store;
    }

    static SSLContext context(boolean withKey) throws Exception {
        return context(withKey ? "trusted" : null);
    }

    static SSLContext context(String key) throws Exception {
        KeyManagerFactory own = null;
        if (key != null) {
            own = KeyManagerFactory.getInstance(KeyManagerFactory.getDefaultAlgorithm());
            own.init(store(key), "password".toCharArray());
        }
        TrustManagerFactory trusted = TrustManagerFactory.getInstance(TrustManagerFactory.getDefaultAlgorithm());
        trusted.init(store("trust"));
        SSLContext context = SSLContext.getInstance("TLS");
        context.init(own == null ? null : own.getKeyManagers(), trusted.getTrustManagers(), null);
        return context;
    }

    static void sockets(String protocol, boolean certificate) throws Exception {
        try (SSLServerSocket server = (SSLServerSocket) context(true).getServerSocketFactory()
                .createServerSocket(0, 1, InetAddress.getLoopbackAddress())) {
            server.setEnabledProtocols(new String[] {protocol});
            if (certificate) {
                server.setNeedClientAuth(true);
            } else {
                server.setWantClientAuth(true);
            }
            Thread thread = new Thread(() -> {
                try (SSLSocket socket = (SSLSocket) server.accept()) {
                    int read = socket.getInputStream().read();
                    String caller = "nobody";
                    try {
                        caller = socket.getSession().getPeerPrincipal().getName();
                    } catch (javax.net.ssl.SSLPeerUnverifiedException e) {
                        // It was asked, and sent none.
                    }
                    System.out.println("server saw " + caller);
                    socket.getOutputStream().write(read + 1);
                } catch (Exception e) {
                    System.out.println("server " + e.getClass().getSimpleName());
                }
            });
            thread.start();
            try (SSLSocket socket = (SSLSocket) context(certificate ? "caller" : null).getSocketFactory()
                    .createSocket("localhost", server.getLocalPort())) {
                socket.getOutputStream().write(41);
                System.out.println(socket.getSession().getProtocol() + " " + socket.getSession().getCipherSuite() + " "
                        + socket.getInputStream().read() + " "
                        + ((X509Certificate) socket.getSession().getPeerCertificates()[0]).getSubjectX500Principal());
            } catch (SSLException e) {
                System.out.println("client " + e.getClass().getSimpleName());
            }
            thread.join();
        }
    }

    static void engines(String protocol) throws Exception {
        SSLEngine client = context(false).createSSLEngine("localhost", 443);
        client.setUseClientMode(true);
        SSLEngine server = context(true).createSSLEngine();
        server.setUseClientMode(false);
        client.setEnabledProtocols(new String[] {protocol});
        ByteBuffer toServer = ByteBuffer.allocate(40_000);
        ByteBuffer toClient = ByteBuffer.allocate(40_000);
        ByteBuffer plain = ByteBuffer.allocate(40_000);
        ByteBuffer hello = ByteBuffer.wrap("hello".getBytes());
        int tasks = 0;
        client.beginHandshake();
        server.beginHandshake();
        for (int turn = 0; turn < 50; turn++) {
            client.wrap(hello, toServer);
            server.wrap(ByteBuffer.allocate(0), toClient);
            for (SSLEngine engine : new SSLEngine[] {client, server}) {
                ByteBuffer in = engine == client ? toClient : toServer;
                in.flip();
                while (in.hasRemaining() && engine.unwrap(in, plain).bytesConsumed() > 0) {
                    tasks += run(engine);
                }
                in.compact();
                tasks += run(engine);
            }
            if (plain.position() >= 5 && client.getHandshakeStatus() == HandshakeStatus.NOT_HANDSHAKING) {
                break;
            }
        }
        plain.flip();
        byte[] text = new byte[plain.remaining()];
        plain.get(text);
        System.out.println(server.getSession().getProtocol() + " engine " + new String(text) + " tasks " + (tasks > 0));
    }

    static int run(SSLEngine engine) {
        int count = 0;
        for (Runnable task = engine.getDelegatedTask(); task != null; task = engine.getDelegatedTask()) {
            task.run();
            count++;
        }
        return count;
    }

    /** The default context takes its key and whom it trusts from the properties of the system. */
    static void properties() throws Exception {
        System.setProperty("javax.net.ssl.keyStore", keys.resolve("trusted.p12").toString());
        System.setProperty("javax.net.ssl.keyStorePassword", "password");
        System.setProperty("javax.net.ssl.trustStore", keys.resolve("trust.p12").toString());
        System.setProperty("javax.net.ssl.trustStorePassword", "password");
        try (SSLServerSocket server = (SSLServerSocket) javax.net.ssl.SSLServerSocketFactory.getDefault()
                .createServerSocket(0, 1, InetAddress.getLoopbackAddress())) {
            Thread thread = new Thread(() -> {
                try (SSLSocket socket = (SSLSocket) server.accept()) {
                    socket.getOutputStream().write(7);
                } catch (Exception e) {
                    System.out.println("server " + e.getClass().getSimpleName());
                }
            });
            thread.start();
            try (SSLSocket socket = (SSLSocket) javax.net.ssl.SSLSocketFactory.getDefault()
                    .createSocket("localhost", server.getLocalPort())) {
                System.out.println("default " + socket.getInputStream().read());
            }
            thread.join();
        }
    }
}
