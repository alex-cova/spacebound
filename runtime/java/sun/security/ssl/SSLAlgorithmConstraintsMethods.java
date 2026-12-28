package sun.security.ssl;

import java.security.AlgorithmConstraints;
import javax.net.ssl.SSLEngine;
import javax.net.ssl.SSLParameters;
import javax.net.ssl.SSLSocket;

/** Methods that replace those of <code>SSLAlgorithmConstraints</code>. See the README of these sources. */
final class SSLAlgorithmConstraintsMethods {
    /** The JDK's method asks the handshake of its own connections first. */
    static AlgorithmConstraints getUserSpecifiedConstraints(SSLEngine engine) {
        SSLParameters parameters = engine == null ? null : engine.getSSLParameters();
        return parameters == null ? null : parameters.getAlgorithmConstraints();
    }

    static AlgorithmConstraints getUserSpecifiedConstraints(SSLSocket socket) {
        SSLParameters parameters = socket == null ? null : socket.getSSLParameters();
        return parameters == null ? null : parameters.getAlgorithmConstraints();
    }
}
