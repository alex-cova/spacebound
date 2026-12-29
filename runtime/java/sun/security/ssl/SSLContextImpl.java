package sun.security.ssl;

import java.security.KeyManagementException;
import java.security.SecureRandom;
import javax.net.ssl.KeyManager;
import javax.net.ssl.SSLContextSpi;
import javax.net.ssl.SSLEngine;
import javax.net.ssl.SSLException;
import javax.net.ssl.SSLParameters;
import javax.net.ssl.SSLServerSocketFactory;
import javax.net.ssl.SSLSessionContext;
import javax.net.ssl.SSLSocketFactory;
import javax.net.ssl.TrustManager;
import javax.net.ssl.X509TrustManager;

import sun.security.action.GetPropertyAction;

/** A context for clients of the TLS library of the system. */
public final class SSLContextImpl extends SSLContextSpi {
    static final String[] SUPPORTED_PROTOCOLS = {"TLSv1.3", "TLSv1.2", "TLSv1.1", "TLSv1", "SSLv3", "SSLv2Hello"};

    private final boolean isDefault;
    private final String[] protocols;
    private boolean isInitialized;
    /** Null leaves the check to the system. */
    private X509TrustManager trustManager;

    private SSLContextImpl(boolean isDefault, String... protocols) {
        this.isDefault = isDefault;
        this.isInitialized = isDefault;
        this.protocols = protocols;
    }

    /** Null if the JDK has no such context. */
    public static SSLContextImpl of(String protocol) {
        switch (protocol) {
            case "Default": return new SSLContextImpl(true, clientProtocols());
            case "TLS": case "SSL": return new SSLContextImpl(false, clientProtocols());
            case "TLSv1.3": return new SSLContextImpl(false, "TLSv1.3", "TLSv1.2");
            case "TLSv1.2": return new SSLContextImpl(false, "TLSv1.2");
            // The JDK turns these versions off by default.
            case "TLSv1.1": case "TLSv1": case "SSLv3": return new SSLContextImpl(false);
            default: return null;
        }
    }

    private static String[] clientProtocols() {
        String names = GetPropertyAction.privilegedGetProperty("jdk.tls.client.protocols");
        if (names == null || names.isEmpty()) return new String[] {"TLSv1.3", "TLSv1.2"};
        String[] protocols = names.split(",");
        for (int i = 0; i < protocols.length; i++) protocols[i] = protocols[i].trim();
        SSLSocketImpl.checkProtocols(protocols);
        return protocols;
    }

    String[] protocols() {
        return protocols.clone();
    }

    X509TrustManager trustManager() {
        return trustManager;
    }

    /** Files that only the JDK's own implementation reads. */
    void checkProperties() throws SSLException {
        if (!isDefault) return;
        for (String name : new String[] {"javax.net.ssl.trustStore", "javax.net.ssl.keyStore"}) {
            if (GetPropertyAction.privilegedGetProperty(name) != null) {
                throw new SSLException("Spacebound does not support the property " + name
                    + ". The system decides which certificates it trusts");
            }
        }
    }

    @Override
    protected void engineInit(KeyManager[] keys, TrustManager[] trust, SecureRandom random)
            throws KeyManagementException {
        if (isDefault) throw new KeyManagementException("Default SSLContext is initialized automatically");
        if (keys != null && keys.length > 0) {
            throw new KeyManagementException("Spacebound does not support certificates of clients");
        }
        if (trust != null) {
            X509TrustManager chosen = null;
            for (TrustManager manager : trust) {
                if (manager instanceof X509TrustManager) {
                    chosen = (X509TrustManager) manager;
                    break;
                }
            }
            if (chosen == null) {
                throw new KeyManagementException("No X509TrustManager implementation available");
            }
            trustManager = chosen;
        }
        isInitialized = true;
    }

    @Override
    protected SSLSocketFactory engineGetSocketFactory() {
        if (!isInitialized) throw new IllegalStateException("SSLContext is not initialized");
        return new SSLSocketFactoryImpl(this);
    }

    @Override
    protected SSLServerSocketFactory engineGetServerSocketFactory() {
        throw new UnsupportedOperationException("Spacebound does not support servers with TLS");
    }

    @Override
    protected SSLEngine engineCreateSSLEngine() {
        return engineCreateSSLEngine(null, -1);
    }

    @Override
    protected SSLEngine engineCreateSSLEngine(String host, int port) {
        if (!isInitialized) throw new IllegalStateException("SSLContext is not initialized");
        return new SSLEngineImpl(this, host, port);
    }

    @Override
    protected SSLSessionContext engineGetServerSessionContext() {
        return null;
    }

    @Override
    protected SSLSessionContext engineGetClientSessionContext() {
        return null;
    }

    @Override
    protected SSLParameters engineGetDefaultSSLParameters() {
        return new SSLParameters(SystemTLS.SUITES.clone(), protocols());
    }

    @Override
    protected SSLParameters engineGetSupportedSSLParameters() {
        return new SSLParameters(SystemTLS.SUITES.clone(), SUPPORTED_PROTOCOLS.clone());
    }
}
