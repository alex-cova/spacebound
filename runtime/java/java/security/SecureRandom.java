package java.security;

import jdk.internal.util.random.RandomSupport.RandomGeneratorProperties;
import java.util.Objects;
import java.util.Random;

/**
 * Random numbers of the operating system. Asking for {@code SHA1PRNG} gives the JDK's generator of
 * that name, whose numbers repeat for a seed. The other algorithms of the JDK give no numbers that
 * a program could expect, so here they all take them from the system.
 */
@RandomGeneratorProperties(name = "SecureRandom", isStochastic = true)
public class SecureRandom extends Random {
    @java.io.Serial
    private static final long serialVersionUID = 4940670005562187L;

    /** Null for the system's numbers. */
    private final transient SecureRandomSpi spi;
    private final String algorithm;

    public SecureRandom() {
        this(null, "NativePRNG");
    }

    public SecureRandom(byte[] seed) {
        this();
        Objects.requireNonNull(seed);
    }

    protected SecureRandom(SecureRandomSpi secureRandomSpi, Provider provider) {
        this(secureRandomSpi, "unknown");
    }

    private SecureRandom(SecureRandomSpi spi, String algorithm) {
        super(0);
        this.spi = spi;
        this.algorithm = algorithm;
    }

    public static SecureRandom getInstance(String algorithm) throws NoSuchAlgorithmException {
        Objects.requireNonNull(algorithm, "null algorithm name");
        for (String known : new String[] {"NativePRNG", "DRBG", "NativePRNGBlocking", "NativePRNGNonBlocking"}) {
            if (known.equalsIgnoreCase(algorithm)) {
                return new SecureRandom(null, algorithm);
            }
        }
        if (algorithm.equalsIgnoreCase("SHA1PRNG")) {
            return new SecureRandom(new sun.security.provider.SecureRandom(), algorithm);
        }
        throw new NoSuchAlgorithmException(algorithm + " SecureRandom not available");
    }

    public static SecureRandom getInstance(String algorithm, SecureRandomParameters params)
            throws NoSuchAlgorithmException {
        Objects.requireNonNull(algorithm, "null algorithm name");
        if (params == null) throw new IllegalArgumentException("params cannot be null");
        return getInstance(algorithm);
    }

    public static SecureRandom getInstance(String algorithm, SecureRandomParameters params, String provider)
            throws NoSuchAlgorithmException, NoSuchProviderException {
        Objects.requireNonNull(algorithm, "null algorithm name");
        if (params == null) throw new IllegalArgumentException("params cannot be null");
        return getInstance(algorithm, provider);
    }

    public static SecureRandom getInstance(String algorithm, SecureRandomParameters params, Provider provider)
            throws NoSuchAlgorithmException {
        Objects.requireNonNull(algorithm, "null algorithm name");
        if (params == null) throw new IllegalArgumentException("params cannot be null");
        return getInstance(algorithm, provider);
    }

    public static SecureRandom getInstance(String algorithm, String provider)
            throws NoSuchAlgorithmException, NoSuchProviderException {
        if (provider == null || provider.isEmpty()) {
            throw new IllegalArgumentException("missing provider");
        }
        if (!provider.equals("SUN")) {
            if (Security.getProvider(provider) == null) {
                throw new NoSuchProviderException("no such provider: " + provider);
            }
            throw missing(algorithm, provider);
        }
        return ofSun(algorithm);
    }

    public static SecureRandom getInstance(String algorithm, Provider provider) throws NoSuchAlgorithmException {
        if (provider == null) {
            throw new IllegalArgumentException("missing provider");
        }
        if (!provider.getName().equals("SUN")) {
            throw missing(algorithm, provider.getName());
        }
        return ofSun(algorithm);
    }

    private static SecureRandom ofSun(String algorithm) throws NoSuchAlgorithmException {
        try {
            return getInstance(algorithm);
        } catch (NoSuchAlgorithmException e) {
            throw missing(algorithm, "SUN");
        }
    }

    private static NoSuchAlgorithmException missing(String algorithm, String provider) {
        return new NoSuchAlgorithmException("no such algorithm: " + algorithm + " for provider " + provider);
    }

    public static SecureRandom getInstanceStrong() throws NoSuchAlgorithmException {
        return new SecureRandom(null, "NativePRNGBlocking");
    }

    public final Provider getProvider() {
        return algorithm.equals("unknown") ? null : Security.getProvider("SUN");
    }

    public String getAlgorithm() {
        return algorithm;
    }

    public SecureRandomParameters getParameters() {
        return spi == null ? null : spi.engineGetParameters();
    }

    @Override
    public String toString() {
        return spi == null ? algorithm : spi.toString();
    }

    public void setSeed(byte[] seed) {
        if (spi != null) {
            spi.engineSetSeed(seed);
        } else {
            Objects.requireNonNull(seed);
        }
    }

    /** {@code Random} calls it with 0 for a new object. */
    @Override
    public void setSeed(long seed) {
        if (seed != 0) {
            byte[] bytes = new byte[8];
            for (int i = 0; i < 8; i++) {
                bytes[i] = (byte) seed;
                seed >>= 8;
            }
            setSeed(bytes);
        }
    }

    @Override
    public void nextBytes(byte[] bytes) {
        if (spi != null) {
            spi.engineNextBytes(bytes);
        } else {
            fill(bytes);
        }
    }

    public void nextBytes(byte[] bytes, SecureRandomParameters params) {
        if (params == null) {
            throw new IllegalArgumentException("params cannot be null");
        }
        Objects.requireNonNull(bytes);
        if (spi == null) {
            throw new UnsupportedOperationException();
        }
        spi.engineNextBytes(bytes, params);
    }

    @Override
    protected final int next(int numBits) {
        int count = (numBits + 7) / 8;
        byte[] bytes = new byte[count];
        nextBytes(bytes);
        int next = 0;
        for (byte b : bytes) {
            next = (next << 8) + (b & 0xFF);
        }
        return next >>> (count * 8 - numBits);
    }

    public static byte[] getSeed(int numBytes) {
        return new SecureRandom().generateSeed(numBytes);
    }

    public byte[] generateSeed(int numBytes) {
        if (numBytes < 0) {
            throw new IllegalArgumentException("numBytes cannot be negative");
        }
        if (spi != null) {
            return spi.engineGenerateSeed(numBytes);
        }
        byte[] seed = new byte[numBytes];
        fill(seed);
        return seed;
    }

    public void reseed() {
        if (spi == null) {
            throw new UnsupportedOperationException();
        }
        spi.engineReseed(null);
    }

    public void reseed(SecureRandomParameters params) {
        if (params == null) {
            throw new IllegalArgumentException("params cannot be null");
        }
        if (spi == null) {
            throw new UnsupportedOperationException();
        }
        spi.engineReseed(params);
    }

    private static native void fill(byte[] bytes);
}
