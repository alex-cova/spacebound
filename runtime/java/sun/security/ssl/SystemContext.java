package sun.security.ssl;

import java.security.KeyManagementException;
import java.security.NoSuchAlgorithmException;
import java.security.SecureRandom;
import java.security.Security;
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

/**
 * A context for clients of the TLS library of the system, which is faster than
 * the JDK's own code. With keys, and so for servers, it is the JDK's context.
 */
public final class SystemContext extends SSLContextSpi {
    static final String[] SUPPORTED_PROTOCOLS = {"TLSv1.3", "TLSv1.2", "TLSv1.1", "TLSv1", "SSLv3", "SSLv2Hello"};

    private final String name;
    private final boolean isDefault;
    private final String[] protocols;
    private boolean isInitialized;
    /** Null leaves the check to the system. */
    private X509TrustManager trustManager;
    /** The JDK's context, if this one has keys. */
    private SSLContextImpl withKeys;
    /** The JDK's context for a server without keys, which can only turn clients away. */
    private SSLContextImpl withoutKeys;

    private SystemContext(String name, String... protocols) {
        this.name = name;
        this.isDefault = name.equals("Default");
        this.isInitialized = isDefault;
        this.protocols = protocols;
    }

    /** Null if the JDK has no such context. */
    public static SystemContext of(String protocol) {
        switch (protocol) {
            case "Default": return new SystemContext(protocol, clientProtocols());
            case "TLS": case "SSL": return new SystemContext(protocol, clientProtocols());
            case "TLSv1.3": return new SystemContext(protocol, "TLSv1.3", "TLSv1.2");
            case "TLSv1.2": return new SystemContext(protocol, "TLSv1.2");
            // The JDK turns these versions off by default.
            case "TLSv1.1": case "TLSv1": case "SSLv3": return new SystemContext(protocol);
            default: return null;
        }
    }

    private static String[] clientProtocols() {
        String names = GetPropertyAction.privilegedGetProperty("jdk.tls.client.protocols");
        if (names == null || names.isEmpty()) return new String[] {"TLSv1.3", "TLSv1.2"};
        String[] protocols = names.split(",");
        for (int i = 0; i < protocols.length; i++) protocols[i] = protocols[i].trim();
        SystemSocket.checkProtocols(protocols);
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
            withKeys = implementation();
            withKeys.engineInit(keys, trust, random);
            return;
        }
        withKeys = null;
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

    /** The build has it if the program uses key managers or sockets of servers. */
    private SSLContextImpl implementation() {
        try {
            return (SSLContextImpl) Security.getProvider("SunJSSE").getService("SSLContext", name).newInstance(null);
        } catch (NoSuchAlgorithmException e) {
            throw new UnsupportedOperationException(
                "Spacebound: the build saw no use of a KeyManagerFactory or of a server's socket with TLS", e);
        }
    }

    private synchronized SSLContextImpl forServers() {
        if (withKeys != null) return withKeys;
        if (!isInitialized) throw new IllegalStateException("SSLContext is not initialized");
        if (withoutKeys == null) {
            SSLContextImpl made = implementation();
            if (!isDefault) {
                try {
                    made.engineInit(null, trustManager == null ? null : new TrustManager[] {trustManager}, null);
                } catch (KeyManagementException e) {
                    throw new IllegalStateException(e);
                }
            }
            withoutKeys = made;
        }
        return withoutKeys;
    }

    @Override
    protected SSLSocketFactory engineGetSocketFactory() {
        if (withKeys != null) return withKeys.engineGetSocketFactory();
        if (!isInitialized) throw new IllegalStateException("SSLContext is not initialized");
        return new SystemSocketFactory(this);
    }

    @Override
    protected SSLServerSocketFactory engineGetServerSocketFactory() {
        return forServers().engineGetServerSocketFactory();
    }

    @Override
    protected SSLEngine engineCreateSSLEngine() {
        if (withKeys != null) return withKeys.engineCreateSSLEngine();
        return engineCreateSSLEngine(null, -1);
    }

    @Override
    protected SSLEngine engineCreateSSLEngine(String host, int port) {
        if (withKeys != null) return withKeys.engineCreateSSLEngine(host, port);
        if (!isInitialized) throw new IllegalStateException("SSLContext is not initialized");
        return new SystemEngine(this, host, port);
    }

    @Override
    protected SSLSessionContext engineGetServerSessionContext() {
        return withKeys == null ? null : withKeys.engineGetServerSessionContext();
    }

    @Override
    protected SSLSessionContext engineGetClientSessionContext() {
        return withKeys == null ? null : withKeys.engineGetClientSessionContext();
    }

    @Override
    protected SSLParameters engineGetDefaultSSLParameters() {
        if (withKeys != null) return super.engineGetDefaultSSLParameters();
        return new SSLParameters(SystemTLS.SUITES.clone(), protocols());
    }

    @Override
    protected SSLParameters engineGetSupportedSSLParameters() {
        if (withKeys != null) return super.engineGetSupportedSSLParameters();
        return new SSLParameters(SystemTLS.SUITES.clone(), SUPPORTED_PROTOCOLS.clone());
    }
}
