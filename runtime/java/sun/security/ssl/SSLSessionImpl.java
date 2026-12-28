package sun.security.ssl;

import java.io.IOException;
import java.security.Principal;
import java.security.cert.Certificate;
import java.security.cert.CertificateException;
import java.security.cert.X509Certificate;
import java.util.Collection;
import java.util.Collections;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import javax.net.ssl.ExtendedSSLSession;
import javax.net.ssl.SNIServerName;
import javax.net.ssl.SSLPeerUnverifiedException;
import javax.net.ssl.SSLSessionBindingEvent;
import javax.net.ssl.SSLSessionBindingListener;
import javax.net.ssl.SSLSessionContext;

import sun.security.x509.X509CertImpl;

final class SSLSessionImpl extends ExtendedSSLSession {
    private final String suite;
    private final String protocol;
    private final String host;
    private final int port;
    private final byte[] id;
    private final byte[][] encoded;
    private final long created = System.currentTimeMillis();
    private final Map<String, Object> values = new HashMap<>();
    private X509Certificate[] certificates;
    private boolean isInvalidated;

    /** The session of a socket before its handshake. */
    SSLSessionImpl() {
        this("SSL_NULL_WITH_NULL_NULL", "NONE", null, -1, new byte[0], new byte[0][]);
    }

    SSLSessionImpl(String suite, String protocol, String host, int port, byte[] id, byte[][] certificates) {
        this.suite = suite;
        this.protocol = protocol;
        this.host = host;
        this.port = port;
        this.id = id;
        this.encoded = certificates;
    }

    synchronized X509Certificate[] certificates() throws CertificateException {
        if (certificates == null) {
            X509Certificate[] parsed = new X509Certificate[encoded.length];
            for (int i = 0; i < parsed.length; i++) parsed[i] = new X509CertImpl(encoded[i]);
            certificates = parsed;
        }
        return certificates;
    }

    /** What the JDK calls the way to agree on a key, for a trust manager. */
    String authType() {
        int end = suite.indexOf("_WITH_");
        return end < 0 ? "UNKNOWN" : suite.substring("TLS_".length(), end);
    }

    @Override
    public byte[] getId() {
        return id.clone();
    }

    @Override
    public SSLSessionContext getSessionContext() {
        return null;
    }

    @Override
    public long getCreationTime() {
        return created;
    }

    @Override
    public long getLastAccessedTime() {
        return created;
    }

    @Override
    public synchronized void invalidate() {
        isInvalidated = true;
    }

    @Override
    public synchronized boolean isValid() {
        return !isInvalidated && encoded.length > 0;
    }

    @Override
    public void putValue(String name, Object value) {
        if (name == null || value == null) throw new IllegalArgumentException("arguments can not be null");
        Object old;
        synchronized (values) {
            old = values.put(name, value);
        }
        if (old instanceof SSLSessionBindingListener) {
            ((SSLSessionBindingListener) old).valueUnbound(new SSLSessionBindingEvent(this, name));
        }
        if (value instanceof SSLSessionBindingListener) {
            ((SSLSessionBindingListener) value).valueBound(new SSLSessionBindingEvent(this, name));
        }
    }

    @Override
    public Object getValue(String name) {
        if (name == null) throw new IllegalArgumentException("argument can not be null");
        synchronized (values) {
            return values.get(name);
        }
    }

    @Override
    public void removeValue(String name) {
        if (name == null) throw new IllegalArgumentException("argument can not be null");
        Object old;
        synchronized (values) {
            old = values.remove(name);
        }
        if (old instanceof SSLSessionBindingListener) {
            ((SSLSessionBindingListener) old).valueUnbound(new SSLSessionBindingEvent(this, name));
        }
    }

    @Override
    public String[] getValueNames() {
        synchronized (values) {
            return values.keySet().toArray(new String[0]);
        }
    }

    @Override
    public Certificate[] getPeerCertificates() throws SSLPeerUnverifiedException {
        if (encoded.length == 0) throw new SSLPeerUnverifiedException("peer not authenticated");
        try {
            return certificates().clone();
        } catch (CertificateException e) {
            throw new SSLPeerUnverifiedException(e.getMessage());
        }
    }

    @Override
    public Certificate[] getLocalCertificates() {
        return null;
    }

    @Override
    public Principal getPeerPrincipal() throws SSLPeerUnverifiedException {
        return ((X509Certificate) getPeerCertificates()[0]).getSubjectX500Principal();
    }

    @Override
    public Principal getLocalPrincipal() {
        return null;
    }

    @Override
    public String getCipherSuite() {
        return suite;
    }

    @Override
    public String getProtocol() {
        return protocol;
    }

    @Override
    public String getPeerHost() {
        return host;
    }

    @Override
    public int getPeerPort() {
        return port;
    }

    @Override
    public int getPacketBufferSize() {
        return 16709;
    }

    @Override
    public int getApplicationBufferSize() {
        return 16704;
    }

    @Override
    public String[] getLocalSupportedSignatureAlgorithms() {
        // Those of the JDK. A trust manager allows no others.
        return encoded.length == 0 ? new String[0] : new String[] {
            "SHA256withECDSA", "SHA384withECDSA", "SHA512withECDSA", "Ed25519", "Ed448", "RSASSA-PSS", "RSASSA-PSS",
            "RSASSA-PSS", "RSASSA-PSS", "RSASSA-PSS", "RSASSA-PSS", "SHA256withRSA", "SHA384withRSA", "SHA512withRSA",
            "SHA1withECDSA", "SHA1withRSA",
        };
    }

    @Override
    public String[] getPeerSupportedSignatureAlgorithms() {
        return new String[0];
    }

    @Override
    public List<SNIServerName> getRequestedServerNames() {
        return Collections.emptyList();
    }

    @Override
    public List<byte[]> getStatusResponses() {
        return Collections.emptyList();
    }

    public boolean isPSK() {
        return false;
    }

    @Override
    public int hashCode() {
        return System.identityHashCode(this);
    }

    @Override
    public boolean equals(Object other) {
        return this == other;
    }

    public X509Certificate[] getCertificateChain() throws SSLPeerUnverifiedException {
        if (encoded.length == 0) {
            throw new SSLPeerUnverifiedException("peer not authenticated");
        }
        try {
            return certificates().clone();
        } catch (CertificateException e) {
            throw new SSLPeerUnverifiedException(e.getMessage());
        }
    }

    public long getTicketCreationTime() {
        return 0L;
    }

    public java.net.InetAddress getPeerAddress() {
        return null;
    }

    public Collection<sun.security.ssl.SignatureScheme> getLocalSupportedSignatureSchemes() {
        return Collections.emptyList();
    }

    @Override
    public String toString() {
        return "Session(" + created + "|" + suite + ")";
    }
}
