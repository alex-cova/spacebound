package sun.security.ssl;

import java.io.IOException;
import java.io.InputStream;
import java.net.InetAddress;
import java.net.Socket;
import javax.net.ssl.SSLSocketFactory;

public final class SystemSocketFactory extends SSLSocketFactory {
    private final SystemContext context;

    public SystemSocketFactory() throws Exception {
        this(SystemContext.of("Default"));
    }

    SystemSocketFactory(SystemContext context) {
        this.context = context;
    }

    @Override
    public Socket createSocket() {
        return new SystemSocket(context);
    }

    @Override
    public Socket createSocket(String host, int port) throws IOException {
        return new SystemSocket(context, host, port, null, 0);
    }

    @Override
    public Socket createSocket(Socket socket, String host, int port, boolean autoClose) throws IOException {
        return new SystemSocket(context, socket, host, autoClose);
    }

    @Override
    public Socket createSocket(Socket socket, InputStream consumed, boolean autoClose) {
        if (socket == null) throw new NullPointerException("the existing socket cannot be null");
        throw new UnsupportedOperationException("Spacebound does not support servers with TLS");
    }

    @Override
    public Socket createSocket(InetAddress address, int port) throws IOException {
        return new SystemSocket(context, address, port, null, 0);
    }

    @Override
    public Socket createSocket(String host, int port, InetAddress localAddress, int localPort) throws IOException {
        return new SystemSocket(context, host, port, localAddress, localPort);
    }

    @Override
    public Socket createSocket(InetAddress address, int port, InetAddress localAddress, int localPort)
            throws IOException {
        return new SystemSocket(context, address, port, localAddress, localPort);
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
