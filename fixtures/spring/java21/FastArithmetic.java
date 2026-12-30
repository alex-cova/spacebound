import java.math.BigInteger;
import java.security.MessageDigest;
import java.util.Arrays;
import java.util.HexFormat;
import java.util.Random;
import javax.crypto.AEADBadTagException;
import javax.crypto.Cipher;
import javax.crypto.spec.GCMParameterSpec;
import javax.crypto.spec.IvParameterSpec;
import javax.crypto.spec.SecretKeySpec;

/** The arithmetic of encryption for many sizes. The runtime has code of its own for its inner loops. */
public class FastArithmetic {
    private static final Random RANDOM = new Random(42);
    private static MessageDigest all;

    public static void main(String[] args) throws Exception {
        all = MessageDigest.getInstance("SHA-256");
        numbers();
        digests();
        ciphers();
        gcm();
    }

    private static byte[] bytes(int count) {
        byte[] made = new byte[count];
        RANDOM.nextBytes(made);
        return made;
    }

    private static void done(String name) {
        System.out.println(name + " " + HexFormat.of().formatHex(all.digest()));
    }

    private static void numbers() {
        for (int bits : new int[] {1, 31, 32, 33, 64, 127, 512, 1000, 1024, 1536, 2047, 2048, 2560, 3072, 4096, 7000}) {
            for (int other : new int[] {1, 32, 65, bits}) {
                BigInteger a = new BigInteger(bits, RANDOM), b = new BigInteger(other, RANDOM).negate();
                all.update(a.multiply(b).toByteArray());
                all.update(a.multiply(a).toByteArray());
                all.update(a.pow(3).toByteArray());
            }
        }
        done("products");
        for (int bits : new int[] {2, 31, 32, 33, 63, 64, 65, 96, 128, 160, 256, 511, 512, 521, 1024, 1056, 2048, 2080}) {
            for (int i = 0; i < 4; i++) {
                BigInteger odd = new BigInteger(bits, RANDOM).setBit(bits - 1).setBit(0);
                BigInteger base = i == 3 ? odd.subtract(BigInteger.ONE) : new BigInteger(bits + 10, RANDOM);
                BigInteger power = new BigInteger(bits > 1100 ? 60 : bits, RANDOM);
                all.update(base.modPow(power, odd).toByteArray());
                all.update(base.modPow(power, odd.add(BigInteger.ONE)).toByteArray());
            }
            // All ones, for the carries.
            BigInteger ones = BigInteger.ONE.shiftLeft(bits).subtract(BigInteger.ONE);
            all.update(ones.subtract(BigInteger.ONE).modPow(BigInteger.valueOf(65537), ones).toByteArray());
            all.update(ones.multiply(ones).toByteArray());
        }
        done("powers");
        BigInteger huge = new BigInteger(16500, RANDOM).setBit(0);
        all.update(BigInteger.TWO.modPow(BigInteger.valueOf(65537), huge).toByteArray());
        done("a huge power");
    }

    private static void digests() throws Exception {
        for (String name : new String[] {"MD5", "SHA-1", "SHA-224", "SHA-256", "SHA-384", "SHA-512", "SHA-512/256"}) {
            MessageDigest digest = MessageDigest.getInstance(name);
            for (int size = 0; size < 300; size++) all.update(digest.digest(bytes(size)));
            byte[] large = bytes(100_003);
            for (int at = 0; at < large.length;) {
                int part = Math.min(1 + RANDOM.nextInt(999), large.length - at);
                digest.update(large, at, part);
                at += part;
            }
            all.update(digest.digest());
            System.out.println(name + " " + HexFormat.of().formatHex(digest.digest("abc".getBytes())));
            done("all of " + name);
        }
    }

    private static void ciphers() throws Exception {
        for (int size : new int[] {16, 24, 32}) {
            SecretKeySpec key = new SecretKeySpec(bytes(size), "AES");
            for (String mode : new String[] {"ECB/PKCS5Padding", "CBC/PKCS5Padding", "CTR/NoPadding", "CFB8/NoPadding", "OFB/NoPadding"}) {
                Cipher cipher = Cipher.getInstance("AES/" + mode);
                for (int length : new int[] {0, 1, 15, 16, 17, 100, 4096, 5001}) {
                    byte[] text = bytes(length);
                    if (mode.startsWith("ECB")) cipher.init(Cipher.ENCRYPT_MODE, key);
                    else cipher.init(Cipher.ENCRYPT_MODE, key, new IvParameterSpec(bytes(16)));
                    byte[] secret = cipher.doFinal(text);
                    all.update(secret);
                    if (mode.startsWith("ECB")) cipher.init(Cipher.DECRYPT_MODE, key);
                    else cipher.init(Cipher.DECRYPT_MODE, key, new IvParameterSpec(cipher.getIV()));
                    if (!Arrays.equals(text, cipher.doFinal(secret))) System.out.println("wrong: " + size + " " + mode + " " + length);
                }
            }
            done("AES of " + size);
        }
    }

    private static void gcm() throws Exception {
        for (int size : new int[] {16, 32}) {
            SecretKeySpec key = new SecretKeySpec(bytes(size), "AES");
            Cipher cipher = Cipher.getInstance("AES/GCM/NoPadding");
            for (int length : new int[] {0, 1, 16, 31, 768, 5000, 40_001}) {
                byte[] text = bytes(length), more = bytes(length % 77);
                GCMParameterSpec start = new GCMParameterSpec(128, bytes(length == 768 ? 20 : 12));
                cipher.init(Cipher.ENCRYPT_MODE, key, start);
                cipher.updateAAD(more);
                byte[] secret = cipher.doFinal(text);
                all.update(secret);
                cipher.init(Cipher.DECRYPT_MODE, key, start);
                cipher.updateAAD(more);
                if (!Arrays.equals(text, cipher.doFinal(secret))) System.out.println("wrong: " + size + " " + length);
                secret[length / 2] ^= 1;
                cipher.init(Cipher.DECRYPT_MODE, key, start);
                cipher.updateAAD(more);
                try {
                    cipher.doFinal(secret);
                    System.out.println("took a changed text");
                } catch (AEADBadTagException e) {
                    all.update((byte) 1);
                }
            }
            done("GCM of " + size);
        }
    }
}
