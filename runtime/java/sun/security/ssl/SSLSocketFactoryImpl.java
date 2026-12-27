package sun.security.ssl;

import java.io.IOException;
import java.io.InputStream;
import java.net.InetAddress;
import java.net.Socket;
import javax.net.ssl.SSLSocketFactory;

public final class SSLSocketFactoryImpl extends SSLSocketFactory {
    private final SSLContextImpl context;

    public SSLSocketFactoryImpl() throws Exception {
        this(SSLContextImpl.of("Default"));
    }

    SSLSocketFactoryImpl(SSLContextImpl context) {
        this.context = context;
    }

    @Override
    public Socket createSocket() {
        return new SSLSocketImpl(context);
    }

    @Override
    public Socket createSocket(String host, int port) throws IOException {
        return new SSLSocketImpl(context, host, port, null, 0);
    }

    @Override
    public Socket createSocket(Socket socket, String host, int port, boolean autoClose) throws IOException {
        return new SSLSocketImpl(context, socket, host, autoClose);
    }

    @Override
    public Socket createSocket(Socket socket, InputStream consumed, boolean autoClose) {
        if (socket == null) throw new NullPointerException("the existing socket cannot be null");
        throw new UnsupportedOperationException("Spacebound does not support servers with TLS");
    }

    @Override
    public Socket createSocket(InetAddress address, int port) throws IOException {
        return new SSLSocketImpl(context, address, port, null, 0);
    }

    @Override
    public Socket createSocket(String host, int port, InetAddress localAddress, int localPort) throws IOException {
        return new SSLSocketImpl(context, host, port, localAddress, localPort);
    }

    @Override
    public Socket createSocket(InetAddress address, int port, InetAddress localAddress, int localPort)
            throws IOException {
        return new SSLSocketImpl(context, address, port, localAddress, localPort);
    }

    @Override
    public String[] getDefaultCipherSuites() {
        return SystemTLS.SUITES.clone();
    }

    @Override
    public String[] getSupportedCipherSuites() {
        return SystemTLS.SUITES.clone();
    }
}
