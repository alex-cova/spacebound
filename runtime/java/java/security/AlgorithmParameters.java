package java.security;

import java.io.IOException;
import java.security.spec.AlgorithmParameterSpec;
import java.security.spec.InvalidParameterSpecException;

/** The JDK's class asks security providers for an implementation. There are none. */
public class AlgorithmParameters {
    private final AlgorithmParametersSpi implementation;
    private final Provider provider;
    private final String algorithm;

    protected AlgorithmParameters(AlgorithmParametersSpi implementation, Provider provider, String algorithm) {
        this.implementation = implementation;
        this.provider = provider;
        this.algorithm = algorithm;
    }

    public final String getAlgorithm() {
        return algorithm;
    }

    public static AlgorithmParameters getInstance(String algorithm) throws NoSuchAlgorithmException {
        if (algorithm == null) throw new NullPointerException("null algorithm name");
        throw new NoSuchAlgorithmException(algorithm + " AlgorithmParameters not available in Spacebound");
    }

    public static AlgorithmParameters getInstance(String algorithm, String provider)
            throws NoSuchAlgorithmException, NoSuchProviderException {
        return getInstance(algorithm);
    }

    public static AlgorithmParameters getInstance(String algorithm, Provider provider)
            throws NoSuchAlgorithmException {
        return getInstance(algorithm);
    }

    public final Provider getProvider() {
        return provider;
    }

    public final void init(AlgorithmParameterSpec specification) throws InvalidParameterSpecException {
        implementation.engineInit(specification);
    }

    public final void init(byte[] bytes) throws IOException {
        implementation.engineInit(bytes);
    }

    public final void init(byte[] bytes, String format) throws IOException {
        implementation.engineInit(bytes, format);
    }

    public final <T extends AlgorithmParameterSpec> T getParameterSpec(Class<T> type)
            throws InvalidParameterSpecException {
        return implementation.engineGetParameterSpec(type);
    }

    public final byte[] getEncoded() throws IOException {
        return implementation.engineGetEncoded();
    }

    public final byte[] getEncoded(String format) throws IOException {
        return implementation.engineGetEncoded(format);
    }

    public final String toString() {
        return implementation.engineToString();
    }
}
