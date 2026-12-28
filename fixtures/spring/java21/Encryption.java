import java.io.ByteArrayInputStream;
import java.io.ByteArrayOutputStream;
import java.nio.charset.StandardCharsets;
import java.security.DigestInputStream;
import java.security.MessageDigest;
import java.security.MessageDigestSpi;
import java.security.Provider;
import java.security.SecureRandom;
import java.security.Security;
import java.util.Arrays;
import java.util.HexFormat;
import java.util.concurrent.Callable;
import javax.crypto.Cipher;
import javax.crypto.CipherInputStream;
import javax.crypto.CipherOutputStream;
import javax.crypto.KeyGenerator;
import javax.crypto.Mac;
import javax.crypto.SealedObject;
import javax.crypto.SecretKey;
import javax.crypto.SecretKeyFactory;
import javax.crypto.spec.DESedeKeySpec;
import javax.crypto.spec.GCMParameterSpec;
import javax.crypto.spec.IvParameterSpec;
import javax.crypto.spec.PBEKeySpec;
import javax.crypto.spec.PBEParameterSpec;
import javax.crypto.spec.SecretKeySpec;

/** Digests, authentication codes and ciphers with keys that both parties know. */
public class Encryption {
    private static final byte[] TEXT = "hello world, sixteen+".getBytes(StandardCharsets.UTF_8);

    static void show(String name, Callable<?> task) {
        try {
            Object result = task.call();
            System.out.println(name + ": " + (result instanceof byte[] bytes ? HexFormat.of().formatHex(bytes) : result));
        } catch (Exception e) {
            System.out.println(name + ": " + e + (e.getCause() == null ? "" : " because of " + e.getCause()));
        }
    }

    static SecretKeySpec key(int length, String algorithm) {
        byte[] key = new byte[length];
        for (int i = 0; i < length; i++) key[i] = (byte) (i * 7);
        return new SecretKeySpec(key, algorithm);
    }

    /** A provider of the program, as libraries have. */
    static class Own extends Provider {
        Own() {
            super("Own", "1.0", "a test");
            put("MessageDigest.SUM", Sum.class.getName());
            put("Alg.Alias.MessageDigest.ADD", "SUM");
        }
    }

    public static class Sum extends MessageDigestSpi {
        private int sum;

        public Sum() {}

        @Override
        protected void engineUpdate(byte input) {
            sum += input;
        }

        @Override
        protected void engineUpdate(byte[] input, int offset, int length) {
            for (int i = 0; i < length; i++) engineUpdate(input[offset + i]);
        }

        @Override
        protected byte[] engineDigest() {
            byte[] digest = {(byte) sum};
            engineReset();
            return digest;
        }

        @Override
        protected void engineReset() {
            sum = 0;
        }
    }

    static byte[] cipher(String algorithm, int mode, SecretKey key, java.security.spec.AlgorithmParameterSpec parameters, byte[] input)
            throws Exception {
        Cipher cipher = Cipher.getInstance(algorithm);
        cipher.init(mode, key, parameters);
        return cipher.doFinal(input);
    }

    public static void main(String[] args) {
        for (String name : new String[] {"MD5", "SHA-1", "SHA-224", "SHA-256", "SHA-512", "SHA-512/256", "SHA3-256", "none"}) {
            show(name, () -> MessageDigest.getInstance(name).digest(TEXT));
        }
        for (String name : new String[] {"HmacMD5", "HmacSHA1", "HmacSHA256", "HmacSHA512", "HmacSHA3-256"}) {
            show(name, () -> {
                Mac mac = Mac.getInstance(name);
                mac.init(key(20, name));
                return mac.doFinal(TEXT);
            });
        }

        IvParameterSpec start = new IvParameterSpec(new byte[16]);
        for (String name : new String[] {"AES/CBC/PKCS5Padding", "AES/CTR/NoPadding", "AES/CFB8/NoPadding"}) {
            show(name, () -> {
                byte[] encrypted = cipher(name, Cipher.ENCRYPT_MODE, key(16, "AES"), start, TEXT);
                byte[] text = cipher(name, Cipher.DECRYPT_MODE, key(16, "AES"), start, encrypted);
                return HexFormat.of().formatHex(encrypted) + " " + new String(text, StandardCharsets.UTF_8);
            });
        }
        GCMParameterSpec tag = new GCMParameterSpec(128, new byte[12]);
        show("AES/GCM", () -> cipher("AES/GCM/NoPadding", Cipher.ENCRYPT_MODE, key(32, "AES"), tag, TEXT));
        show("ChaCha20-Poly1305", () -> cipher("ChaCha20-Poly1305", Cipher.ENCRYPT_MODE, key(32, "ChaCha20"),
                new IvParameterSpec(new byte[12]), TEXT));
        show("DESede", () -> cipher("DESede/CBC/PKCS5Padding", Cipher.ENCRYPT_MODE,
                SecretKeyFactory.getInstance("DESede").generateSecret(new DESedeKeySpec(key(24, "DESede").getEncoded())),
                new IvParameterSpec(new byte[8]), TEXT));
        show("AESWrap", () -> {
            Cipher cipher = Cipher.getInstance("AESWrap");
            cipher.init(Cipher.WRAP_MODE, key(16, "AES"));
            return cipher.wrap(key(16, "AES"));
        });

        show("PBKDF2", () -> SecretKeyFactory.getInstance("PBKDF2WithHmacSHA256")
                .generateSecret(new PBEKeySpec("password".toCharArray(), "salt".getBytes(StandardCharsets.UTF_8), 1000, 256)).getEncoded());
        show("password", () -> cipher("PBEWithHmacSHA256AndAES_256", Cipher.ENCRYPT_MODE,
                SecretKeyFactory.getInstance("PBEWithHmacSHA256AndAES_256").generateSecret(new PBEKeySpec("password".toCharArray())),
                new PBEParameterSpec(new byte[8], 1000, start), TEXT));
        show("generated", () -> {
            KeyGenerator keys = KeyGenerator.getInstance("AES");
            keys.init(256);
            return keys.generateKey().getEncoded().length + " " + KeyGenerator.getInstance("HmacSHA256").generateKey().getAlgorithm();
        });
        show("seed", () -> {
            SecureRandom random = SecureRandom.getInstance("SHA1PRNG");
            random.setSeed(5);
            return random.nextLong();
        });

        show("wrong tag", () -> cipher("AES/GCM/NoPadding", Cipher.DECRYPT_MODE, key(16, "AES"), tag, new byte[20]));
        show("wrong padding", () -> cipher("AES/CBC/PKCS5Padding", Cipher.DECRYPT_MODE, key(16, "AES"), start, new byte[16]));
        show("wrong length", () -> cipher("AES/CBC/PKCS5Padding", Cipher.ENCRYPT_MODE, key(5, "AES"), start, TEXT));
        show("no cipher", () -> Cipher.getInstance("Foo/Bar/Baz"));
        show("key length", () -> Cipher.getMaxAllowedKeyLength("AES"));

        show("cipher streams", () -> {
            Cipher cipher = Cipher.getInstance("AES/CTR/NoPadding");
            cipher.init(Cipher.ENCRYPT_MODE, key(16, "AES"), start);
            ByteArrayOutputStream encrypted = new ByteArrayOutputStream();
            try (CipherOutputStream out = new CipherOutputStream(encrypted, cipher)) {
                out.write(TEXT);
            }
            cipher.init(Cipher.DECRYPT_MODE, key(16, "AES"), start);
            try (CipherInputStream in = new CipherInputStream(new ByteArrayInputStream(encrypted.toByteArray()), cipher)) {
                return new String(in.readAllBytes(), StandardCharsets.UTF_8);
            }
        });
        show("digest stream", () -> {
            DigestInputStream in = new DigestInputStream(new ByteArrayInputStream(TEXT), MessageDigest.getInstance("SHA-256"));
            in.readAllBytes();
            return in.getMessageDigest().digest();
        });
        show("sealed", () -> {
            Cipher cipher = Cipher.getInstance("AES");
            cipher.init(Cipher.ENCRYPT_MODE, key(16, "AES"));
            return new SealedObject("text", cipher).getObject(key(16, "AES"));
        });

        show("own provider", () -> {
            Security.addProvider(new Own());
            MessageDigest digest = MessageDigest.getInstance("ADD");
            return Arrays.toString(digest.digest(new byte[] {1, 2, 3})) + " " + digest.getProvider();
        });
        show("without it", () -> {
            Security.removeProvider("Own");
            return MessageDigest.getInstance("ADD");
        });
    }
}
