package java.security;

import java.security.spec.InvalidKeySpecException;
import java.security.spec.KeySpec;
import java.security.spec.X509EncodedKeySpec;

import sun.security.x509.X509Key;

/**
 * The JDK's class asks security providers for an implementation. This one only
 * makes the public keys of certificates, which stay encoded.
 */
public class KeyFactory {
    private final Provider provider;
    private final String algorithm;

    protected KeyFactory(KeyFactorySpi implementation, Provider provider, String algorithm) {
        if (implementation != null) throw unsupported("a KeyFactory of a program");
        this.provider = provider;
        this.algorithm = algorithm;
    }

    private static UnsupportedOperationException unsupported(String what) {
        return new UnsupportedOperationException("Spacebound does not support " + what);
    }

    public static KeyFactory getInstance(String algorithm) throws NoSuchAlgorithmException {
        if (algorithm == null) throw new NullPointerException("null algorithm name");
        return new KeyFactory(null, null, algorithm);
    }

    public static KeyFactory getInstance(String algorithm, String provider)
            throws NoSuchAlgorithmException, NoSuchProviderException {
        return getInstance(algorithm);
    }

    public static KeyFactory getInstance(String algorithm, Provider provider) throws NoSuchAlgorithmException {
        return getInstance(algorithm);
    }

    public final Provider getProvider() {
        return provider;
    }

    public final String getAlgorithm() {
        return algorithm;
    }

    public final PublicKey generatePublic(KeySpec specification) throws InvalidKeySpecException {
        if (!(specification instanceof X509EncodedKeySpec)) throw unsupported("public keys from numbers");
        X509Key key = new X509Key();
        try {
            key.decode(((X509EncodedKeySpec) specification).getEncoded());
        } catch (InvalidKeyException e) {
            throw new InvalidKeySpecException(e);
        }
        return key;
    }

    public final PrivateKey generatePrivate(KeySpec specification) throws InvalidKeySpecException {
        throw unsupported("private keys");
    }

    public final <T extends KeySpec> T getKeySpec(Key key, Class<T> type) throws InvalidKeySpecException {
        throw unsupported("the numbers of a key");
    }

    public final Key translateKey(Key key) throws InvalidKeyException {
        throw unsupported("KeyFactory.translateKey");
    }
}
