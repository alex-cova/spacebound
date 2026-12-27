package sun.security.ssl;

import java.io.EOFException;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.net.InetAddress;
import java.net.InetSocketAddress;
import java.net.Socket;
import java.net.SocketAddress;
import java.net.SocketException;
import java.net.UnknownHostException;
import java.security.cert.CertificateException;
import java.security.cert.X509Certificate;
import java.util.ArrayList;
import java.util.List;
import java.util.Objects;
import java.util.concurrent.locks.ReentrantLock;
import java.util.function.BiFunction;
import javax.net.ssl.HandshakeCompletedEvent;
import javax.net.ssl.HandshakeCompletedListener;
import javax.net.ssl.SNIHostName;
import javax.net.ssl.SNIServerName;
import javax.net.ssl.SSLException;
import javax.net.ssl.SSLHandshakeException;
import javax.net.ssl.SSLParameters;
import javax.net.ssl.SSLSession;
import javax.net.ssl.SSLSocket;
import javax.net.ssl.X509ExtendedTrustManager;
import javax.net.ssl.X509TrustManager;

import sun.net.util.IPAddressUtil;
import sun.security.util.HostnameChecker;

/**
 * A socket of a client that gives its bytes to the TLS library of the system.
 * The network below it is a socket of the JDK, so timeouts and `close` work as
 * they do there.
 */
public final class SSLSocketImpl extends BaseSSLSocketImpl {
    private final SSLContextImpl context;
    private final boolean closesSocket;

    /** Held during a handshake, and to read, with the buffer for input. */
    private final ReentrantLock readLock = new ReentrantLock();
    /** Held to write to the network, with the buffer for output. */
    private final ReentrantLock writeLock = new ReentrantLock();
    /** Held for each call of the library, never while the network blocks. */
    private final Object library = new Object();

    private byte[] inputBuffer;
    private byte[] outputBuffer;
    private long tls;
    private volatile boolean isConnected;
    private volatile boolean isClosed;
    /** Why the connection ended. */
    private IOException failure;

    private String peerHost;
    private String[] protocols;
    /** Null leaves them to the library. */
    private String[] suites;
    private String identification;
    private List<SNIServerName> serverNames;
    private boolean createsSessions = true;
    private volatile SSLSessionImpl session = new SSLSessionImpl();
    private SSLSessionImpl handshakeSession;
    private final List<HandshakeCompletedListener> listeners = new ArrayList<>();

    SSLSocketImpl(SSLContextImpl context) {
        super();
        this.context = context;
        this.closesSocket = true;
        this.protocols = context.protocols();
    }

    SSLSocketImpl(SSLContextImpl context, String host, int port, InetAddress localAddress, int localPort)
            throws IOException {
        this(context);
        peerHost = host;
        connect(host == null
            ? new InetSocketAddress(InetAddress.getByName(null), port)
            : new InetSocketAddress(host, port), localAddress, localPort);
    }

    SSLSocketImpl(SSLContextImpl context, InetAddress address, int port, InetAddress localAddress, int localPort)
            throws IOException {
        this(context);
        connect(new InetSocketAddress(address, port), localAddress, localPort);
    }

    SSLSocketImpl(SSLContextImpl context, Socket socket, String host, boolean closesSocket) throws IOException {
        super(socket);
        if (!socket.isConnected()) throw new SocketException("Underlying socket is not connected");
        this.context = context;
        this.closesSocket = closesSocket;
        this.protocols = context.protocols();
        this.peerHost = host;
    }

    private void connect(InetSocketAddress address, InetAddress localAddress, int localPort) throws IOException {
        try {
            if (localAddress != null || localPort > 0) bind(new InetSocketAddress(localAddress, localPort));
            connect(address, 0);
        } catch (IOException e) {
            close();
            throw e;
        }
    }

    @Override
    public void connect(SocketAddress endpoint, int timeout) throws IOException {
        if (isLayered()) throw new SocketException("Already connected");
        if (!(endpoint instanceof InetSocketAddress)) throw new SocketException("Unsupported address type");
        InetSocketAddress address = (InetSocketAddress) endpoint;
        if (address.isUnresolved()) throw new UnknownHostException(address.getHostName());
        super.connect(endpoint, timeout);
        if (peerHost == null || peerHost.isEmpty()) peerHost = address.getHostString();
    }

    // Settings

    static void checkProtocols(String[] names) {
        if (names == null) throw new IllegalArgumentException("Protocols cannot be null");
        for (String name : names) {
            boolean isKnown = false;
            for (String known : SSLContextImpl.SUPPORTED_PROTOCOLS) isKnown |= known.equals(name);
            if (!isKnown) throw new IllegalArgumentException("Unsupported protocol: " + name);
        }
    }

    @Override
    public String[] getSupportedCipherSuites() {
        return SystemTLS.SUITES.clone();
    }

    @Override
    public synchronized String[] getEnabledCipherSuites() {
        return suites == null ? SystemTLS.SUITES.clone() : suites.clone();
    }

    @Override
    public synchronized void setEnabledCipherSuites(String[] names) {
        if (names == null || names.length == 0) throw new IllegalArgumentException("CipherSuites cannot be null");
        for (String name : names) SystemTLS.suiteNumber(name);
        suites = names.clone();
    }

    @Override
    public String[] getSupportedProtocols() {
        return SSLContextImpl.SUPPORTED_PROTOCOLS.clone();
    }

    @Override
    public synchronized String[] getEnabledProtocols() {
        return protocols.clone();
    }

    @Override
    public synchronized void setEnabledProtocols(String[] names) {
        checkProtocols(names);
        protocols = names.clone();
    }

    @Override
    public synchronized SSLParameters getSSLParameters() {
        SSLParameters parameters = new SSLParameters(getEnabledCipherSuites(), getEnabledProtocols());
        if (identification != null) parameters.setEndpointIdentificationAlgorithm(identification);
        if (serverNames != null) parameters.setServerNames(serverNames);
        return parameters;
    }

    @Override
    public synchronized void setSSLParameters(SSLParameters parameters) {
        if (parameters.getCipherSuites() != null) setEnabledCipherSuites(parameters.getCipherSuites());
        if (parameters.getProtocols() != null) setEnabledProtocols(parameters.getProtocols());
        if (parameters.getEndpointIdentificationAlgorithm() != null) {
            identification = parameters.getEndpointIdentificationAlgorithm();
        }
        if (parameters.getServerNames() != null) serverNames = parameters.getServerNames();
    }

    @Override
    public void setUseClientMode(boolean isClient) {
        if (!isClient) throw new UnsupportedOperationException("Spacebound does not support servers with TLS");
    }

    @Override
    public boolean getUseClientMode() {
        return true;
    }

    @Override
    public void setNeedClientAuth(boolean needs) {}

    @Override
    public boolean getNeedClientAuth() {
        return false;
    }

    @Override
    public void setWantClientAuth(boolean wants) {}

    @Override
    public boolean getWantClientAuth() {
        return false;
    }

    @Override
    public synchronized void setEnableSessionCreation(boolean creates) {
        createsSessions = creates;
    }

    @Override
    public synchronized boolean getEnableSessionCreation() {
        return createsSessions;
    }

    /** The JDK's client for `https` calls it. */
    public synchronized void setHost(String host) {
        peerHost = host;
    }

    @Override
    public void setSoTimeout(int timeout) throws SocketException {
        super.setSoTimeout(timeout);
    }

    public String getPeerHost() {
        return peerHost;
    }

    public int getPeerPort() {
        return getPort();
    }

    public boolean useDelegatedTask() {
        return false;
    }

    public void shutdown() throws IOException {
        close();
    }

    // The handshake

    @Override
    public void addHandshakeCompletedListener(HandshakeCompletedListener listener) {
        if (listener == null) throw new IllegalArgumentException("listener is null");
        synchronized (listeners) {
            listeners.add(listener);
        }
    }

    @Override
    public void removeHandshakeCompletedListener(HandshakeCompletedListener listener) {
        if (listener == null) throw new IllegalArgumentException("listener is null");
        synchronized (listeners) {
            if (!listeners.remove(listener)) throw new IllegalArgumentException("listener not registered");
        }
    }

    @Override
    public void startHandshake() throws IOException {
        if (!isConnected()) throw new SocketException("Socket is not connected");
        readLock.lock();
        try {
            if (isConnected) return;
            checkOpen();
            try {
                handshake();
            } catch (IOException e) {
                end(e);
                throw e;
            } catch (RuntimeException | Error e) {
                end(new SSLException(e));
                throw e;
            }
        } finally {
            readLock.unlock();
        }
        tellListeners();
    }

    private void handshake() throws IOException {
        context.checkProperties();
        X509TrustManager manager = context.trustManager();
        String name;
        synchronized (this) {
            boolean has12 = false, has13 = false;
            for (String protocol : protocols) {
                has12 |= protocol.equals("TLSv1.2");
                has13 |= protocol.equals("TLSv1.3");
            }
            if (!has12 && !has13) {
                throw new SSLHandshakeException(
                    "No appropriate protocol (protocol is disabled or cipher suites are inappropriate)");
            }
            if (!createsSessions) throw new SSLHandshakeException("No existing session to resume");
            name = nameToSend();
            synchronized (library) {
                tls = SystemTLS.open(name, manager == null, has12, has13, SystemTLS.suiteNumbers(suites));
                if (tls == 0) {
                    throw new SSLException("https needs OpenSSL 1.1.1 or 3 (libssl.so), which this system does not have");
                }
            }
        }
        inputBuffer = new byte[16384 + 512];
        while (true) {
            int step;
            synchronized (library) {
                checkLibrary();
                step = SystemTLS.handshake(tls);
            }
            // Also an alert that says why it failed.
            IOException reason = step == SystemTLS.FAILED ? libraryFailure(true) : null;
            try {
                sendOutput();
            } catch (IOException e) {
                throw reason == null ? e : reason;
            }
            if (reason != null) throw reason;
            if (step == SystemTLS.DONE) break;
            if (step == SystemTLS.CLOSED || !takeInput()) {
                SSLHandshakeException ended = new SSLHandshakeException("Remote host terminated the handshake");
                ended.initCause(new EOFException("SSL peer shut down incorrectly"));
                throw ended;
            }
        }
        SSLSessionImpl made;
        synchronized (library) {
            checkLibrary();
            List<byte[]> chain = new ArrayList<>();
            for (byte[] one; (one = SystemTLS.certificate(tls, chain.size())) != null;) chain.add(one);
            made = new SSLSessionImpl(
                SystemTLS.suiteName(SystemTLS.suite(tls)), SystemTLS.version(tls) == 13 ? "TLSv1.3" : "TLSv1.2",
                peerHost, getPort(), SystemTLS.sessionId(tls), chain.toArray(new byte[0][]));
        }
        handshakeSession = made;
        try {
            checkPeer(made, manager, name);
        } catch (CertificateException e) {
            SSLHandshakeException untrusted = new SSLHandshakeException("(certificate_unknown) " + e.getMessage());
            untrusted.initCause(e);
            throw untrusted;
        }
        handshakeSession = null;
        session = made;
        isConnected = true;
    }

    /** The host, unless it is an address or has a single label, as in the JDK. */
    private String nameToSend() {
        if (serverNames != null) {
            for (SNIServerName name : serverNames) {
                if (name instanceof SNIHostName) return ((SNIHostName) name).getAsciiName();
            }
            return null;
        }
        String host = peerHost;
        if (host == null || host.indexOf('.') <= 0 || host.endsWith(".") || IPAddressUtil.isIPv4LiteralAddress(host)
                || host.indexOf(':') >= 0) {
            return null;
        }
        return host;
    }

    /** The checks that the library does not do. */
    private void checkPeer(SSLSessionImpl made, X509TrustManager manager, String name) throws CertificateException {
        if (manager instanceof X509ExtendedTrustManager) {
            ((X509ExtendedTrustManager) manager).checkServerTrusted(made.certificates().clone(), made.authType(), this);
            return;
        }
        if (manager != null) manager.checkServerTrusted(made.certificates().clone(), made.authType());
        String algorithm;
        synchronized (this) {
            algorithm = identification;
        }
        if (algorithm == null || algorithm.isEmpty()) return;
        byte kind;
        if (algorithm.equalsIgnoreCase("HTTPS")) {
            kind = HostnameChecker.TYPE_TLS;
        } else if (algorithm.equalsIgnoreCase("LDAPS")) {
            kind = HostnameChecker.TYPE_LDAP;
        } else {
            throw new CertificateException("Unknown identification algorithm: " + algorithm);
        }
        String host = peerHost == null ? "" : peerHost;
        if (host.startsWith("[") && host.endsWith("]")) host = host.substring(1, host.length() - 1);
        X509Certificate certificate = made.certificates()[0];
        if (name != null && !name.equalsIgnoreCase(host)) {
            try {
                HostnameChecker.getInstance(kind).match(name, certificate);
                return;
            } catch (CertificateException e) {
                // The name of the peer may match.
            }
        }
        HostnameChecker.getInstance(kind).match(host, certificate);
    }

    private void tellListeners() {
        HandshakeCompletedListener[] told;
        synchronized (listeners) {
            if (listeners.isEmpty()) return;
            told = listeners.toArray(new HandshakeCompletedListener[0]);
        }
        HandshakeCompletedEvent event = new HandshakeCompletedEvent(this, session);
        new Thread(null, new Runnable() {
            @Override
            public void run() {
                for (HandshakeCompletedListener listener : told) listener.handshakeCompleted(event);
            }
        }, "HandshakeCompletedNotify-Thread", 0, false).start();
    }

    @Override
    public SSLSession getSession() {
        if (!isConnected && !isClosed) {
            try {
                startHandshake();
            } catch (IOException e) {
                // The JDK answers with the empty session.
            }
        }
        return session;
    }

    @Override
    public SSLSession getHandshakeSession() {
        return handshakeSession;
    }

    // Reading and writing

    private void checkOpen() throws IOException {
        if (isClosed) throw failure == null ? new SocketException("Socket is closed") : failure;
    }

    /** Called with `library` held. */
    private void checkLibrary() throws IOException {
        if (tls == 0) throw failure == null ? new SocketException("Socket is closed") : failure;
    }

    private IOException libraryFailure(boolean isHandshake) {
        synchronized (library) {
            return tls == 0 ? new SocketException("Socket is closed") : SystemTLS.exception(tls, isHandshake);
        }
    }

    /** Waits for the network. False at its end. */
    private boolean takeInput() throws IOException {
        int count = super.getInputStream().read(inputBuffer, 0, inputBuffer.length);
        if (count < 0) return false;
        synchronized (library) {
            checkLibrary();
            SystemTLS.input(tls, inputBuffer, count);
        }
        return true;
    }

    private void sendOutput() throws IOException {
        synchronized (library) {
            if (tls == 0 || !SystemTLS.hasOutput(tls)) return;
        }
        writeLock.lock();
        try {
            sendOutputLocked();
        } finally {
            writeLock.unlock();
        }
    }

    private void sendOutputLocked() throws IOException {
        if (outputBuffer == null) outputBuffer = new byte[16384 + 512];
        while (true) {
            int count;
            synchronized (library) {
                if (tls == 0) return;
                count = SystemTLS.output(tls, outputBuffer);
            }
            if (count == 0) return;
            super.getOutputStream().write(outputBuffer, 0, count);
        }
    }

    private int read(byte[] bytes, int offset, int length) throws IOException {
        Objects.checkFromIndexSize(offset, length, bytes.length);
        if (length == 0) return 0;
        if (!isConnected) startHandshake();
        readLock.lock();
        try {
            while (true) {
                checkOpen();
                int count;
                synchronized (library) {
                    checkLibrary();
                    count = SystemTLS.read(tls, bytes, offset, length);
                }
                IOException reason = count == SystemTLS.FAILED ? libraryFailure(false) : null;
                // For example an answer to a new key.
                sendOutput();
                if (reason != null) {
                    end(reason);
                    throw reason;
                }
                if (count > 0) return count;
                if (count == SystemTLS.CLOSED || !takeInput()) {
                    // The peer also ends the connection when this side closes it.
                    checkOpen();
                    return -1;
                }
            }
        } finally {
            readLock.unlock();
        }
    }

    private void write(byte[] bytes, int offset, int length) throws IOException {
        Objects.checkFromIndexSize(offset, length, bytes.length);
        if (length == 0) return;
        if (!isConnected) startHandshake();
        writeLock.lock();
        try {
            while (length > 0) {
                checkOpen();
                int part = Math.min(length, SystemTLS.MAX_WRITE);
                int result;
                synchronized (library) {
                    checkLibrary();
                    result = SystemTLS.write(tls, bytes, offset, part);
                }
                if (result != SystemTLS.DONE) {
                    IOException reason = libraryFailure(false);
                    end(reason);
                    throw reason;
                }
                sendOutputLocked();
                offset += part;
                length -= part;
            }
        } finally {
            writeLock.unlock();
        }
    }

    private int available() throws IOException {
        if (isClosed) return 0;
        synchronized (library) {
            return tls == 0 || !isConnected ? 0 : SystemTLS.available(tls);
        }
    }

    @Override
    public InputStream getInputStream() throws IOException {
        if (isClosed) throw new SocketException("Socket is closed");
        if (!isConnected()) throw new SocketException("Socket is not connected");
        return input;
    }

    @Override
    public OutputStream getOutputStream() throws IOException {
        if (isClosed) throw new SocketException("Socket is closed");
        if (!isConnected()) throw new SocketException("Socket is not connected");
        return output;
    }

    private final Input input = new Input();
    private final Output output = new Output();

    private final class Input extends InputStream {
        private final byte[] one = new byte[1];

        @Override
        public synchronized int read() throws IOException {
            return read(one, 0, 1) < 0 ? -1 : one[0] & 0xFF;
        }

        @Override
        public int read(byte[] bytes, int offset, int length) throws IOException {
            return SSLSocketImpl.this.read(bytes, offset, length);
        }

        @Override
        public int available() throws IOException {
            return SSLSocketImpl.this.available();
        }

        @Override
        public void close() throws IOException {
            SSLSocketImpl.this.close();
        }
    }

    private final class Output extends OutputStream {
        @Override
        public void write(int value) throws IOException {
            write(new byte[] {(byte) value}, 0, 1);
        }

        @Override
        public void write(byte[] bytes, int offset, int length) throws IOException {
            SSLSocketImpl.this.write(bytes, offset, length);
        }

        @Override
        public void close() throws IOException {
            SSLSocketImpl.this.close();
        }
    }

    // The end

    /** Closes the connection after a failure. Later calls throw it again. */
    private void end(IOException reason) {
        if (failure == null && !isClosed) failure = reason;
        try {
            close();
        } catch (IOException e) {
            // The first failure matters.
        }
    }

    @Override
    public boolean isClosed() {
        return isClosed;
    }

    @Override
    public void close() throws IOException {
        synchronized (library) {
            if (isClosed) return;
            isClosed = true;
        }
        try {
            // Not if another thread is still sending.
            if (isConnected && failure == null && writeLock.tryLock()) {
                try {
                    synchronized (library) {
                        if (tls != 0) SystemTLS.close(tls);
                    }
                    sendOutputLocked();
                } catch (IOException e) {
                    // The peer may be gone.
                } finally {
                    writeLock.unlock();
                }
            }
        } finally {
            synchronized (library) {
                if (tls != 0) SystemTLS.free(tls);
                tls = 0;
            }
            if (closesSocket) super.close();
        }
    }

    @Override
    public void shutdownInput() throws IOException {
        if (isClosed) throw new SocketException("Socket is already closed");
        super.shutdownInput();
    }

    @Override
    public void shutdownOutput() throws IOException {
        if (isClosed) throw new SocketException("Socket is already closed");
        if (isConnected) {
            synchronized (library) {
                if (tls != 0) SystemTLS.close(tls);
            }
            sendOutput();
        }
        super.shutdownOutput();
    }

    @Override
    public String getApplicationProtocol() {
        return isConnected ? "" : null;
    }

    @Override
    public String getHandshakeApplicationProtocol() {
        return null;
    }

    @Override
    public void setHandshakeApplicationProtocolSelector(BiFunction<SSLSocket, List<String>, String> selector) {
        throw new UnsupportedOperationException("Spacebound does not support servers with TLS");
    }

    @Override
    public BiFunction<SSLSocket, List<String>, String> getHandshakeApplicationProtocolSelector() {
        return null;
    }
}
