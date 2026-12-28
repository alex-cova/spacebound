package sun.security.ssl;

import java.io.ByteArrayOutputStream;
import java.io.IOException;
import java.nio.ByteBuffer;
import java.nio.ReadOnlyBufferException;
import java.nio.charset.StandardCharsets;
import java.security.AlgorithmConstraints;
import java.security.cert.CertificateException;
import java.util.ArrayList;
import java.util.List;
import java.util.Objects;
import java.util.function.BiFunction;
import javax.net.ssl.SNIServerName;
import javax.net.ssl.SSLEngine;
import javax.net.ssl.SSLEngineResult;
import javax.net.ssl.SSLEngineResult.HandshakeStatus;
import javax.net.ssl.SSLEngineResult.Status;
import javax.net.ssl.SSLException;
import javax.net.ssl.SSLHandshakeException;
import javax.net.ssl.SSLParameters;
import javax.net.ssl.SSLSession;
import javax.net.ssl.X509ExtendedTrustManager;
import javax.net.ssl.X509TrustManager;

import jdk.internal.ref.CleanerFactory;

/**
 * One side of a connection, that of a client, without a network: the caller
 * moves the bytes. The TLS library of the system makes and reads the records.
 */
final class SSLEngineImpl extends SSLEngine {
    /** The type, the version and the length before each record. */
    private static final int HEADER = 5;
    /** What each record has at least besides the data. */
    private static final int OVERHEAD = 16;

    /** The connection of the library, which has to be freed. */
    private static final class Library implements Runnable {
        long tls;

        @Override
        public synchronized void run() {
            if (tls != 0) SystemTLS.free(tls);
            tls = 0;
        }
    }

    private enum Phase { NEW, HANDSHAKE, CONNECTED }

    private final SSLContextImpl context;
    private final Library library = new Library();
    private Phase phase = Phase.NEW;
    /** Whether the library waits for the peer to go on with the handshake. */
    private boolean needsInput;
    /** Whether to tell the caller that the handshake is over. */
    private boolean isFinished;
    private boolean isInboundDone;
    private boolean isOutboundDone;
    private boolean hasSentEnd;

    private String[] protocols;
    /** Null leaves them to the library. */
    private String[] suites;
    private String[] applicationProtocols = new String[0];
    private String identification;
    private List<SNIServerName> serverNames;
    /** For the trust manager. The library does not know them. */
    private AlgorithmConstraints constraints;
    private boolean createsSessions = true;
    private String sentName;
    private String applicationProtocol;
    private SSLSessionImpl session = new SSLSessionImpl();
    private SSLSessionImpl handshakeSession;
    private byte[] buffer = new byte[16384 + 512];

    SSLEngineImpl(SSLContextImpl context, String host, int port) {
        super(host, port);
        this.context = context;
        this.protocols = context.protocols();
        CleanerFactory.cleaner().register(this, library);
    }

    // The handshake

    @Override
    public synchronized void beginHandshake() throws SSLException {
        if (phase != Phase.NEW) return;
        if (isOutboundDone || isInboundDone) throw new SSLException("Engine is closed");
        context.checkProperties();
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
        sentName = PeerChecks.nameToSend(getPeerHost(), serverNames);
        library.tls = SystemTLS.open(sentName, context.trustManager() == null, has12, has13, SystemTLS.suiteNumbers(suites));
        if (library.tls == 0) {
            throw new SSLException("TLS needs OpenSSL 1.1.1 or 3 (libssl.so), which this system does not have");
        }
        if (applicationProtocols.length > 0) {
            ByteArrayOutputStream names = new ByteArrayOutputStream();
            for (String name : applicationProtocols) {
                byte[] bytes = name.getBytes(StandardCharsets.ISO_8859_1);
                names.write(bytes.length);
                names.writeBytes(bytes);
            }
            SystemTLS.offer(library.tls, names.toByteArray());
        }
        phase = Phase.HANDSHAKE;
    }

    /** Lets the library go on until it waits for the peer. */
    private void handshake() throws SSLException {
        int step = SystemTLS.handshake(library.tls);
        needsInput = step == SystemTLS.NEEDS_INPUT;
        if (step == SystemTLS.FAILED) throw fail(asSSL(SystemTLS.exception(library.tls, true)));
        if (step == SystemTLS.CLOSED) throw fail(new SSLHandshakeException("Remote host terminated the handshake"));
        if (step != SystemTLS.DONE) return;
        List<byte[]> chain = new ArrayList<>();
        for (byte[] one; (one = SystemTLS.certificate(library.tls, chain.size())) != null;) chain.add(one);
        SSLSessionImpl made = new SSLSessionImpl(
            SystemTLS.suiteName(SystemTLS.suite(library.tls)),
            SystemTLS.version(library.tls) == 13 ? "TLSv1.3" : "TLSv1.2", getPeerHost(), getPeerPort(),
            SystemTLS.sessionId(library.tls), chain.toArray(new byte[0][]));
        String chosen = SystemTLS.chosen(library.tls);
        applicationProtocol = chosen == null ? "" : chosen;
        handshakeSession = made;
        try {
            X509TrustManager manager = context.trustManager();
            if (manager instanceof X509ExtendedTrustManager) {
                ((X509ExtendedTrustManager) manager).checkServerTrusted(made.certificates().clone(), made.authType(), this);
            } else {
                if (manager != null) manager.checkServerTrusted(made.certificates().clone(), made.authType());
                PeerChecks.checkName(identification, getPeerHost(), sentName, made.certificates()[0]);
            }
        } catch (CertificateException e) {
            SSLHandshakeException untrusted = new SSLHandshakeException("(certificate_unknown) " + e.getMessage());
            untrusted.initCause(e);
            throw fail(untrusted);
        }
        handshakeSession = null;
        session = made;
        phase = Phase.CONNECTED;
        isFinished = true;
    }

    private static SSLException asSSL(IOException e) {
        return e instanceof SSLException ? (SSLException) e : new SSLException(e);
    }

    /** Ends both sides, but the peer still has to learn it. */
    private SSLException fail(SSLException reason) {
        isInboundDone = true;
        isOutboundDone = true;
        needsInput = false;
        return reason;
    }

    private boolean hasOutput() {
        return library.tls != 0 && SystemTLS.hasOutput(library.tls);
    }

    @Override
    public synchronized HandshakeStatus getHandshakeStatus() {
        return status();
    }

    private HandshakeStatus status() {
        if (phase == Phase.NEW) return HandshakeStatus.NOT_HANDSHAKING;
        if (isOutboundDone) return hasOutput() || !hasSentEnd ? HandshakeStatus.NEED_WRAP : HandshakeStatus.NOT_HANDSHAKING;
        if (phase == Phase.CONNECTED) return isFinished && hasOutput() ? HandshakeStatus.NEED_WRAP : HandshakeStatus.NOT_HANDSHAKING;
        return hasOutput() || !needsInput ? HandshakeStatus.NEED_WRAP : HandshakeStatus.NEED_UNWRAP;
    }

    /** The status for a result, which tells once that the handshake is over. */
    private HandshakeStatus resultStatus() {
        if (isFinished && !hasOutput() && !isOutboundDone) {
            isFinished = false;
            return HandshakeStatus.FINISHED;
        }
        return status();
    }

    // Records

    @Override
    public synchronized SSLEngineResult wrap(ByteBuffer[] sources, int offset, int length, ByteBuffer target)
            throws SSLException {
        if (target == null) throw new IllegalArgumentException("Destination buffer cannot be null");
        if (sources == null) throw new IllegalArgumentException("Source buffer array cannot be null");
        Objects.checkFromIndexSize(offset, length, sources.length);
        for (int i = offset; i < offset + length; i++) {
            if (sources[i] == null) throw new IllegalArgumentException("Source buffer[" + i + "] cannot be null");
        }
        if (target.isReadOnly()) throw new ReadOnlyBufferException();
        if (isOutboundDone && phase == Phase.NEW) return new SSLEngineResult(Status.CLOSED, status(), 0, 0);
        beginHandshake();
        if (target.remaining() < session.getPacketBufferSize()) {
            return new SSLEngineResult(Status.BUFFER_OVERFLOW, status(), 0, 0);
        }
        int consumed = 0;
        if (isOutboundDone) {
            // After a failure the library may already have an alert.
            if (!hasSentEnd && !hasOutput()) SystemTLS.close(library.tls);
            hasSentEnd = true;
        } else if (!hasOutput()) {
            if (phase == Phase.HANDSHAKE) {
                if (needsInput) return new SSLEngineResult(Status.OK, HandshakeStatus.NEED_UNWRAP, 0, 0);
                handshake();
            } else {
                consumed = encrypt(sources, offset, length);
            }
        }
        int produced = takeOutput(target);
        Status status = isOutboundDone && !hasOutput() ? Status.CLOSED : Status.OK;
        HandshakeStatus next = resultStatus();
        freeAtEnd();
        return new SSLEngineResult(status, next, consumed, produced);
    }

    /** At most one record. */
    private int encrypt(ByteBuffer[] sources, int offset, int length) throws SSLException {
        int count = 0;
        for (int i = offset; i < offset + length && count < SystemTLS.MAX_WRITE; i++) {
            int part = Math.min(sources[i].remaining(), SystemTLS.MAX_WRITE - count);
            sources[i].get(buffer, count, part);
            count += part;
        }
        // The library makes no records without data.
        if (count > 0 && SystemTLS.write(library.tls, buffer, 0, count) != SystemTLS.DONE) {
            throw fail(asSSL(SystemTLS.exception(library.tls, false)));
        }
        return count;
    }

    private int takeOutput(ByteBuffer target) {
        int produced = 0;
        while (target.hasRemaining() && hasOutput()) {
            byte[] bytes = target.remaining() < buffer.length ? new byte[target.remaining()] : buffer;
            int count = SystemTLS.output(library.tls, bytes);
            target.put(bytes, 0, count);
            produced += count;
        }
        return produced;
    }

    @Override
    public synchronized SSLEngineResult unwrap(ByteBuffer source, ByteBuffer[] targets, int offset, int length)
            throws SSLException {
        if (source == null) throw new IllegalArgumentException("Source buffer cannot be null");
        if (targets == null) throw new IllegalArgumentException("Destination buffer array cannot be null");
        Objects.checkFromIndexSize(offset, length, targets.length);
        long room = 0;
        for (int i = offset; i < offset + length; i++) {
            if (targets[i] == null) throw new IllegalArgumentException("Destination buffer[" + i + "] cannot be null");
            if (targets[i].isReadOnly()) throw new ReadOnlyBufferException();
            room += targets[i].remaining();
        }
        if (isInboundDone) return new SSLEngineResult(Status.CLOSED, status(), 0, 0);
        beginHandshake();
        if (phase == Phase.HANDSHAKE && (hasOutput() || !needsInput)) {
            return new SSLEngineResult(Status.OK, HandshakeStatus.NEED_WRAP, 0, 0);
        }
        int start = source.position();
        if (source.remaining() < HEADER) return new SSLEngineResult(Status.BUFFER_UNDERFLOW, status(), 0, 0);
        int type = source.get(start) & 0xFF;
        int content = (source.get(start + 3) & 0xFF) << 8 | source.get(start + 4) & 0xFF;
        if (type < 20 || type > 23 || content > 16384 + 2048) {
            throw fail(new SSLException("Unrecognized SSL message, plaintext connection?"));
        }
        int record = HEADER + content;
        if (source.remaining() < record) return new SSLEngineResult(Status.BUFFER_UNDERFLOW, status(), 0, 0);
        if (phase == Phase.CONNECTED && type == 23 && room < Math.min(content - OVERHEAD, 16384)) {
            return new SSLEngineResult(Status.BUFFER_OVERFLOW, status(), 0, 0);
        }
        byte[] bytes = record <= buffer.length ? buffer : new byte[record];
        source.get(bytes, 0, record);
        SystemTLS.input(library.tls, bytes, record);
        int produced = 0;
        if (phase == Phase.HANDSHAKE) {
            handshake();
        } else {
            produced = decrypt(targets, offset, length);
        }
        Status status = isInboundDone ? Status.CLOSED : Status.OK;
        HandshakeStatus next = resultStatus();
        freeAtEnd();
        return new SSLEngineResult(status, next, record, produced);
    }

    private int decrypt(ByteBuffer[] targets, int offset, int length) throws SSLException {
        int produced = 0;
        while (true) {
            int count = SystemTLS.read(library.tls, buffer, 0, 16384);
            if (count == SystemTLS.FAILED) throw fail(asSSL(SystemTLS.exception(library.tls, false)));
            if (count == SystemTLS.CLOSED) {
                isInboundDone = true;
                // Only TLS 1.3 lets this side go on.
                if (!session.getProtocol().equals("TLSv1.3")) isOutboundDone = true;
            }
            if (count <= 0) return produced;
            for (int done = 0, i = offset; done < count; i++) {
                int part = Math.min(targets[i].remaining(), count - done);
                targets[i].put(buffer, done, part);
                done += part;
            }
            produced += count;
        }
    }

    private void freeAtEnd() {
        if (isInboundDone && isOutboundDone && hasSentEnd && !hasOutput()) library.run();
    }

    // The end

    @Override
    public synchronized void closeInbound() throws SSLException {
        if (isInboundDone) return;
        isInboundDone = true;
        boolean isTruncated = phase == Phase.CONNECTED;
        isOutboundDone = true;
        if (phase == Phase.NEW) hasSentEnd = true;
        if (isTruncated) throw new SSLException("closing inbound before receiving peer's close_notify");
    }

    @Override
    public synchronized boolean isInboundDone() {
        return isInboundDone;
    }

    @Override
    public synchronized void closeOutbound() {
        if (isOutboundDone) return;
        isOutboundDone = true;
        if (phase == Phase.NEW) hasSentEnd = true;
    }

    @Override
    public synchronized boolean isOutboundDone() {
        return isOutboundDone && hasSentEnd && !hasOutput();
    }

    /** The checks run in <code>wrap</code> and <code>unwrap</code>. */
    @Override
    public Runnable getDelegatedTask() {
        return null;
    }

    // Settings

    @Override
    public synchronized SSLSession getSession() {
        return session;
    }

    @Override
    public synchronized SSLSession getHandshakeSession() {
        return handshakeSession;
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
        SSLSocketImpl.checkProtocols(names);
        protocols = names.clone();
    }

    @Override
    public synchronized SSLParameters getSSLParameters() {
        SSLParameters parameters = new SSLParameters(getEnabledCipherSuites(), getEnabledProtocols());
        if (identification != null) parameters.setEndpointIdentificationAlgorithm(identification);
        if (serverNames != null) parameters.setServerNames(serverNames);
        parameters.setAlgorithmConstraints(constraints);
        parameters.setApplicationProtocols(applicationProtocols);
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
        constraints = parameters.getAlgorithmConstraints();
        applicationProtocols = parameters.getApplicationProtocols();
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

    @Override
    public synchronized String getApplicationProtocol() {
        return applicationProtocol;
    }

    @Override
    public synchronized String getHandshakeApplicationProtocol() {
        return handshakeSession == null ? null : applicationProtocol;
    }

    @Override
    public void setHandshakeApplicationProtocolSelector(BiFunction<SSLEngine, List<String>, String> selector) {
        throw new UnsupportedOperationException("Spacebound does not support servers with TLS");
    }

    @Override
    public BiFunction<SSLEngine, List<String>, String> getHandshakeApplicationProtocolSelector() {
        return null;
    }
}
