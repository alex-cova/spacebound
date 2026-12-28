import com.sun.net.httpserver.HttpsConfigurator;
import com.sun.net.httpserver.HttpsParameters;
import com.sun.net.httpserver.HttpsServer;
import java.io.BufferedReader;
import java.io.IOException;
import java.io.InputStream;
import java.io.InputStreamReader;
import java.net.InetAddress;
import java.net.InetSocketAddress;
import java.net.Socket;
import java.net.URI;
import java.net.http.HttpClient;
import java.net.http.HttpRequest;
import java.net.http.HttpResponse;
import java.nio.ByteBuffer;
import java.nio.file.Files;
import java.nio.file.Path;
import java.security.KeyStore;
import java.security.Principal;
import java.security.PrivateKey;
import java.security.cert.X509Certificate;
import java.util.Arrays;
import java.util.List;
import java.util.concurrent.Callable;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.Future;
import javax.net.ssl.ExtendedSSLSession;
import javax.net.ssl.KeyManager;
import javax.net.ssl.KeyManagerFactory;
import javax.net.ssl.SNIHostName;
import javax.net.ssl.SNIServerName;
import javax.net.ssl.SSLContext;
import javax.net.ssl.SSLEngine;
import javax.net.ssl.SSLEngineResult;
import javax.net.ssl.SSLEngineResult.HandshakeStatus;
import javax.net.ssl.SSLException;
import javax.net.ssl.SSLParameters;
import javax.net.ssl.SSLServerSocket;
import javax.net.ssl.SSLSession;
import javax.net.ssl.SSLSocket;
import javax.net.ssl.TrustManager;
import javax.net.ssl.TrustManagerFactory;
import javax.net.ssl.X509ExtendedKeyManager;

/** Servers with TLS, and clients that show a certificate. The keys are those of keys.sh. */
public class Servers {
    private static final char[] PASSWORD = "password".toCharArray();
    private static Path keys;
    private static final ExecutorService THREADS = Executors.newCachedThreadPool(work -> {
        Thread thread = new Thread(work);
        thread.setDaemon(true);
        return thread;
    });

    public static void main(String[] args) throws Exception {
        keys = Path.of(args[0]).resolveSibling("keys");
        SSLContext server = context("trusted", true), client = context("client", true), nobody = context(null, true);
        for (String version : new String[] {"TLSv1.3", "TLSv1.2"}) {
            sockets("both show one", server, client, version, true, false);
            sockets("a client without one", server, nobody, version, false, true);
            sockets("a client that needs one", server, nobody, version, true, false);
            sockets("a curve's key", context("curve", true), client, version, true, false);
            sockets("a stranger's client", server, context("untrusted", true), version, true, false);
            sockets("a stranger's server", context("untrusted", true), client, version, false, false);
            engines(server, client, version, new String[] {"h2", "http/1.1"}, new String[] {"http/1.1"});
            engines(server, nobody, version, new String[] {"spdy"}, new String[] {"http/1.1"});
            resumes(version);
        }
        names();
        https(server, client);
        parameters(server);
        parameters(nobody);
    }

    private static KeyStore store(String name) throws Exception {
        KeyStore store = KeyStore.getInstance("PKCS12");
        try (InputStream in = Files.newInputStream(keys.resolve(name + ".p12"))) {
            store.load(in, PASSWORD);
        }
        return store;
    }

    private static KeyManager[] managers(String name) throws Exception {
        KeyManagerFactory factory = KeyManagerFactory.getInstance(KeyManagerFactory.getDefaultAlgorithm());
        factory.init(store(name), PASSWORD);
        return factory.getKeyManagers();
    }

    private static TrustManager[] trust() throws Exception {
        TrustManagerFactory factory = TrustManagerFactory.getInstance("PKIX");
        factory.init(store("trust"));
        return factory.getTrustManagers();
    }

    private static SSLContext context(String name, boolean trusts) throws Exception {
        SSLContext context = SSLContext.getInstance("TLS");
        context.init(name == null ? null : managers(name), trusts ? trust() : null, null);
        return context;
    }

    private static String about(SSLSession session) {
        String peer;
        try {
            peer = session.getPeerPrincipal() + " with " + session.getPeerCertificates().length + " certificates, "
                + session.getPeerCertificates()[0].getPublicKey().getAlgorithm();
        } catch (SSLException e) {
            peer = e.toString();
        }
        Principal own = session.getLocalPrincipal();
        return session.getProtocol() + " " + session.getCipherSuite() + ", peer " + peer + ", own " + own;
    }

    private static void sockets(String name, SSLContext server, SSLContext client, String version, boolean needs,
            boolean wants) throws Exception {
        try (SSLServerSocket listener = (SSLServerSocket) server.getServerSocketFactory()
                .createServerSocket(0, 5, InetAddress.getLoopbackAddress())) {
            listener.setEnabledProtocols(new String[] {version});
            if (needs) listener.setNeedClientAuth(true);
            if (wants) listener.setWantClientAuth(true);
            Future<String> served = THREADS.submit(() -> {
                try (SSLSocket socket = (SSLSocket) listener.accept()) {
                    BufferedReader in = new BufferedReader(new InputStreamReader(socket.getInputStream()));
                    String line = in.readLine();
                    socket.getOutputStream().write(("answer to " + line + "\n").getBytes());
                    return about(socket.getSession());
                } catch (IOException e) {
                    // Which exception depends on who is first to close.
                    return "refused";
                }
            });
            System.out.println("== " + name + ", " + version);
            try (SSLSocket socket = (SSLSocket) client.getSocketFactory().createSocket("localhost", listener.getLocalPort())) {
                socket.setSoTimeout(20000);
                socket.getOutputStream().write("a question\n".getBytes());
                BufferedReader in = new BufferedReader(new InputStreamReader(socket.getInputStream()));
                System.out.println("client: " + in.readLine() + ", " + about(socket.getSession()));
            } catch (IOException e) {
                System.out.println("client: refused");
            }
            System.out.println("server: " + served.get());
        }
    }

    /** Two engines that pass each other what they write. */
    private static void engines(SSLContext server, SSLContext client, String version, String[] offered, String[] known)
            throws Exception {
        System.out.println("== engines, " + version + " " + Arrays.toString(offered));
        SSLEngine a = client.createSSLEngine("localhost", 443), b = server.createSSLEngine();
        a.setUseClientMode(true);
        try {
            b.setUseClientMode(false);
            b.setWantClientAuth(true);
            for (SSLEngine engine : new SSLEngine[] {a, b}) {
                SSLParameters parameters = engine.getSSLParameters();
                parameters.setProtocols(new String[] {version});
                parameters.setApplicationProtocols(engine == a ? offered : known);
                engine.setSSLParameters(parameters);
            }
            ByteBuffer toServer = ByteBuffer.allocate(70000), toClient = ByteBuffer.allocate(70000);
            StringBuilder got = new StringBuilder();
            ByteBuffer question = ByteBuffer.wrap("a question".getBytes()), answer = ByteBuffer.wrap("an answer".getBytes());
            int tasks = 0;
            for (int i = 0; i < 60; i++) {
                tasks += step(a, question, toServer, toClient, got);
                tasks += step(b, answer, toClient, toServer, got);
            }
            System.out.println(got + (tasks > 0 ? " after tasks" : " without tasks"));
            System.out.println("client: " + about(a.getSession()) + ", chose '" + a.getApplicationProtocol() + "'");
            System.out.println("server: " + about(b.getSession()) + ", chose '" + b.getApplicationProtocol() + "'");
            a.closeOutbound();
            step(a, ByteBuffer.allocate(0), toServer, toClient, got);
            step(b, ByteBuffer.allocate(0), toClient, toServer, got);
            System.out.println("closed " + a.isOutboundDone() + " " + b.isInboundDone());
        } catch (SSLException e) {
            System.out.println(e.getClass().getName() + ": " + e.getMessage());
        }
    }

    private static int step(SSLEngine engine, ByteBuffer text, ByteBuffer out, ByteBuffer in, StringBuilder got)
            throws SSLException {
        int tasks = 0;
        for (Runnable task; (task = engine.getDelegatedTask()) != null; tasks++) task.run();
        if (engine.getHandshakeStatus() != HandshakeStatus.NEED_UNWRAP) engine.wrap(text, out);
        in.flip();
        ByteBuffer plain = ByteBuffer.allocate(20000);
        if (in.hasRemaining()) {
            SSLEngineResult result = engine.unwrap(in, plain);
            if (result.bytesProduced() > 0) got.append(new String(plain.array(), 0, plain.position())).append("; ");
        }
        in.compact();
        return tasks;
    }

    /** The second connection of the same two contexts goes on with the session of the first. */
    private static void resumes(String version) throws Exception {
        SSLContext server = context("trusted", true), client = context("client", true);
        try (SSLServerSocket listener = (SSLServerSocket) server.getServerSocketFactory()
                .createServerSocket(0, 5, InetAddress.getLoopbackAddress())) {
            listener.setEnabledProtocols(new String[] {version});
            Callable<Boolean> serve = () -> {
                try (SSLSocket socket = (SSLSocket) listener.accept()) {
                    socket.getOutputStream().write(socket.getInputStream().read());
                    return socket.getInputStream().read() < 0;
                }
            };
            long[] made = new long[2];
            for (int i = 0; i < 2; i++) {
                Future<Boolean> served = THREADS.submit(serve);
                try (SSLSocket socket = (SSLSocket) client.getSocketFactory().createSocket("localhost", listener.getLocalPort())) {
                    socket.getOutputStream().write(7);
                    socket.getInputStream().read();
                    made[i] = socket.getSession().getCreationTime();
                }
                served.get();
                Thread.sleep(20);
            }
            System.out.println("goes on with the session: " + (made[0] == made[1]));
        }
    }

    /** A key manager of the program that chooses a certificate by the name that the client asks for. */
    private static void names() throws Exception {
        X509ExtendedKeyManager trusted = (X509ExtendedKeyManager) managers("trusted")[0];
        X509ExtendedKeyManager curve = (X509ExtendedKeyManager) managers("curve")[0];
        X509ExtendedKeyManager chooses = new X509ExtendedKeyManager() {
            @Override
            public String chooseServerAlias(String type, Principal[] issuers, Socket socket) {
                List<SNIServerName> names = ((ExtendedSSLSession) ((SSLSocket) socket).getHandshakeSession())
                    .getRequestedServerNames();
                boolean asksForCurve = names.stream().anyMatch(name -> ((SNIHostName) name).getAsciiName().equals("curve.test"));
                return asksForCurve ? (type.equals("EC") ? "curve" : null) : (type.equals("RSA") ? "trusted" : null);
            }

            @Override
            public X509Certificate[] getCertificateChain(String alias) {
                return (alias.equals("curve") ? curve : trusted).getCertificateChain("key") != null
                    ? (alias.equals("curve") ? curve : trusted).getCertificateChain("key") : chain(alias);
            }

            private X509Certificate[] chain(String alias) {
                try {
                    return Arrays.stream(store(alias).getCertificateChain("key")).toArray(X509Certificate[]::new);
                } catch (Exception e) {
                    throw new IllegalStateException(e);
                }
            }

            @Override
            public PrivateKey getPrivateKey(String alias) {
                try {
                    return (PrivateKey) store(alias).getKey("key", PASSWORD);
                } catch (Exception e) {
                    throw new IllegalStateException(e);
                }
            }

            @Override
            public String[] getClientAliases(String type, Principal[] issuers) {
                return null;
            }

            @Override
            public String chooseClientAlias(String[] types, Principal[] issuers, Socket socket) {
                return null;
            }

            @Override
            public String[] getServerAliases(String type, Principal[] issuers) {
                return null;
            }
        };
        SSLContext server = SSLContext.getInstance("TLSv1.3");
        server.init(new KeyManager[] {chooses}, null, null);
        try (SSLServerSocket listener = (SSLServerSocket) server.getServerSocketFactory()
                .createServerSocket(0, 5, InetAddress.getLoopbackAddress())) {
            for (String name : new String[] {"curve.test", "www.example.test"}) {
                Future<Integer> served = THREADS.submit(() -> {
                    try (SSLSocket socket = (SSLSocket) listener.accept()) {
                        return socket.getInputStream().read();
                    }
                });
                try (SSLSocket socket = (SSLSocket) context("client", true).getSocketFactory()
                        .createSocket("localhost", listener.getLocalPort())) {
                    SSLParameters parameters = socket.getSSLParameters();
                    parameters.setServerNames(List.of(new SNIHostName(name)));
                    socket.setSSLParameters(parameters);
                    socket.getOutputStream().write(5);
                    System.out.println(name + ": " + about(socket.getSession()));
                    served.get();
                }
            }
        }
    }

    /** The server of `jdk.httpserver`, and the JDK's client, with a certificate and without one. */
    private static void https(SSLContext context, SSLContext client) throws Exception {
        HttpsServer server = HttpsServer.create(new InetSocketAddress(InetAddress.getLoopbackAddress(), 0), 0);
        server.setHttpsConfigurator(new HttpsConfigurator(context) {
            @Override
            public void configure(HttpsParameters parameters) {
                SSLParameters chosen = getSSLContext().getDefaultSSLParameters();
                chosen.setWantClientAuth(true);
                parameters.setSSLParameters(chosen);
            }
        });
        server.createContext("/", exchange -> {
            String who;
            try {
                who = ((com.sun.net.httpserver.HttpsExchange) exchange).getSSLSession().getPeerPrincipal().getName();
            } catch (SSLException e) {
                who = "somebody";
            }
            byte[] text = (exchange.getRequestMethod() + " " + exchange.getRequestURI() + " by " + who).getBytes();
            exchange.sendResponseHeaders(200, text.length);
            exchange.getResponseBody().write(text);
            exchange.close();
        });
        server.start();
        for (SSLContext each : new SSLContext[] {client, context(null, true)}) {
            HttpResponse<String> response = HttpClient.newBuilder().sslContext(each).build().send(
                HttpRequest.newBuilder(URI.create("https://localhost:" + server.getAddress().getPort() + "/a?b=c")).build(),
                HttpResponse.BodyHandlers.ofString());
            System.out.println(response.statusCode() + " " + response.body());
        }
        server.stop(0);
    }

    private static void parameters(SSLContext context) {
        System.out.println(Arrays.toString(context.getDefaultSSLParameters().getProtocols()));
        System.out.println(Arrays.toString(context.getServerSocketFactory().getDefaultCipherSuites()).contains("TLS_AES_128_GCM_SHA256"));
    }
}
