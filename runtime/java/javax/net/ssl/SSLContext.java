package javax.net.ssl;

import java.security.KeyManagementException;
import java.security.NoSuchAlgorithmException;
import java.security.NoSuchProviderException;
import java.security.Provider;
import java.security.SecureRandom;

import sun.security.ssl.SSLContextImpl;

/** The JDK's class asks security providers for an implementation. This one has a single one. */
public class SSLContext {
    private static volatile SSLContext defaultContext;

    private final Provider provider;
    private final SSLContextSpi contextSpi;
    private final String protocol;

    protected SSLContext(SSLContextSpi contextSpi, Provider provider, String protocol) {
        this.contextSpi = contextSpi;
        this.provider = provider;
        this.protocol = protocol;
    }

    public static SSLContext getDefault() throws NoSuchAlgorithmException {
        SSLContext context = defaultContext;
        if (context != null) return context;
        synchronized (SSLContext.class) {
            if (defaultContext == null) defaultContext = getInstance("Default");
            return defaultContext;
        }
    }

    public static void setDefault(SSLContext context) {
        if (context == null) throw new NullPointerException();
        defaultContext = context;
    }

    public static SSLContext getInstance(String protocol) throws NoSuchAlgorithmException {
        if (protocol == null) throw new NullPointerException("null protocol name");
        SSLContextImpl implementation = SSLContextImpl.of(protocol);
        if (implementation == null) {
            throw new NoSuchAlgorithmException(protocol + " SSLContext not available");
        }
        return new SSLContext(implementation, null, protocol);
    }

    public static SSLContext getInstance(String protocol, String provider)
            throws NoSuchAlgorithmException, NoSuchProviderException {
        if (protocol == null) throw new NullPointerException("null protocol name");
        if (provider == null || provider.isEmpty()) throw new IllegalArgumentException("missing provider");
        if (!provider.equals("SunJSSE")) throw new NoSuchProviderException("no such provider: " + provider);
        return getInstance(protocol);
    }

    public static SSLContext getInstance(String protocol, Provider provider) throws NoSuchAlgorithmException {
        if (protocol == null) throw new NullPointerException("null protocol name");
        if (provider == null) throw new IllegalArgumentException("missing provider");
        throw new UnsupportedOperationException("Spacebound: SSLContext.getInstance with a provider");
    }

    public final String getProtocol() {
        return protocol;
    }

    public final Provider getProvider() {
        if (provider == null) throw new UnsupportedOperationException("Spacebound: SSLContext.getProvider");
        return provider;
    }

    public final void init(KeyManager[] keys, TrustManager[] trust, SecureRandom random)
            throws KeyManagementException {
        contextSpi.engineInit(keys, trust, random);
    }

    public final SSLSocketFactory getSocketFactory() {
        return contextSpi.engineGetSocketFactory();
    }

    public final SSLServerSocketFactory getServerSocketFactory() {
        return contextSpi.engineGetServerSocketFactory();
    }

    public final SSLEngine createSSLEngine() {
        return contextSpi.engineCreateSSLEngine();
    }

    public final SSLEngine createSSLEngine(String peerHost, int peerPort) {
        return contextSpi.engineCreateSSLEngine(peerHost, peerPort);
    }

    public final SSLSessionContext getServerSessionContext() {
        return contextSpi.engineGetServerSessionContext();
    }

    public final SSLSessionContext getClientSessionContext() {
        return contextSpi.engineGetClientSessionContext();
    }

    public final SSLParameters getDefaultSSLParameters() {
        return contextSpi.engineGetDefaultSSLParameters();
    }

    public final SSLParameters getSupportedSSLParameters() {
        return contextSpi.engineGetSupportedSSLParameters();
    }
}
