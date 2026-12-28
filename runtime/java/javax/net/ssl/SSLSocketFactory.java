package javax.net.ssl;

import java.io.IOException;
import java.io.InputStream;
import java.net.Socket;
import java.security.NoSuchAlgorithmException;
import javax.net.SocketFactory;

/** The JDK's class can take another default from its security properties. */
public abstract class SSLSocketFactory extends SocketFactory {
    /** The JDK's SSLServerSocketFactory reads both. */
    static final boolean DEBUG = false;

    public SSLSocketFactory() {}

    /** A native program has no file with security properties. */
    static String getSecurityProperty(String name) {
        return null;
    }

    private static final class DefaultFactoryHolder {
        static final SSLSocketFactory FACTORY = find();

        private static SSLSocketFactory find() {
            try {
                return SSLContext.getDefault().getSocketFactory();
            } catch (NoSuchAlgorithmException e) {
                throw new IllegalStateException(e);
            }
        }
    }

    public static SocketFactory getDefault() {
        return DefaultFactoryHolder.FACTORY;
    }

    public abstract String[] getDefaultCipherSuites();

    public abstract String[] getSupportedCipherSuites();

    public abstract Socket createSocket(Socket socket, String host, int port, boolean autoClose) throws IOException;

    public Socket createSocket(Socket socket, InputStream consumed, boolean autoClose) throws IOException {
        throw new UnsupportedOperationException();
    }
}
