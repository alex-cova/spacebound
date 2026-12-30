// JDK computations that the runtime runs as C or processor-instruction loops:
// BigInteger multiply/square/modPow (Karatsuba and Montgomery sizes), CRC32,
// CRC32C, Adler32, message digests with split updates, AES-CTR and AES-GCM.
import java.math.BigInteger;
import java.security.MessageDigest;
import java.util.*;
import java.util.zip.*;
import javax.crypto.Cipher;
import javax.crypto.spec.*;

public class NativeLoops {
    static void p(String k, Object v) { System.out.println(k + " = " + v); }
    static final Random R = new Random(12345);

    public static void main(String[] args) throws Exception {
        for (int bits : new int[]{31, 32, 63, 64, 65, 512, 1023, 2048, 2049, 3000, 8000, 17000}) {
            long h = 0;
            for (int i = 0; i < 6; i++) {
                BigInteger a = new BigInteger(bits, R), b = new BigInteger(bits + i, R), m = new BigInteger(bits, R).setBit(0).setBit(bits - 1);
                if (i == 1) a = a.negate();
                if (i == 2) b = BigInteger.ONE.shiftLeft(bits).subtract(BigInteger.ONE);
                if (i == 3) a = b;
                h = 31 * h + a.multiply(b).hashCode() + a.multiply(a).hashCode() * 7 + b.pow(3).hashCode();
                h = 31 * h + a.mod(m).hashCode() + a.abs().divide(b).hashCode() + a.gcd(b).hashCode();
                if (bits <= 3000) {
                    BigInteger e = new BigInteger(Math.min(bits, 512), R);
                    h = 31 * h + a.modPow(e, m).hashCode() + a.modPow(BigInteger.valueOf(65537), m.shiftLeft(1)).hashCode();
                    if (a.gcd(m).equals(BigInteger.ONE)) h = 31 * h + a.modInverse(m).hashCode();
                }
                h = 31 * h + a.multiply(b).toString().hashCode() + new BigInteger(a.multiply(b).toString(16), 16).subtract(a.multiply(b)).signum();
            }
            p("BigInteger " + bits, h);
        }
        byte[] data = new byte[100_000];
        R.nextBytes(data);
        long h = 0;
        for (int i = 0; i < 300; i++) {
            int off = R.nextInt(5000), len = R.nextInt(i < 250 ? 200 : 60_000);
            CRC32 c = new CRC32();
            CRC32C cc = new CRC32C();
            Adler32 ad = new Adler32();
            c.update(data, off, len); cc.update(data, off, len); ad.update(data, off, len);
            c.update(data[off]); cc.update(data[off]); ad.update(data[off]);
            h = 31 * h + c.getValue() + 3 * cc.getValue() + 5 * ad.getValue();
        }
        p("checksums", h);
        for (String alg : new String[]{"MD5", "SHA-1", "SHA-224", "SHA-256", "SHA-384", "SHA-512", "SHA3-256"}) {
            MessageDigest md = MessageDigest.getInstance(alg);
            long d = 0;
            for (int i = 0; i < 60; i++) {
                int pos = 0, total = R.nextInt(400);
                while (pos < total) { int n = 1 + R.nextInt(130); md.update(data, pos, Math.min(n, total - pos)); pos += n; }
                d = 31 * d + Arrays.hashCode(md.digest());
            }
            d = 31 * d + Arrays.hashCode(md.digest(data));
            p(alg, d);
        }
        for (int keyLen : new int[]{16, 24, 32}) {
            byte[] key = Arrays.copyOfRange(data, 100, 100 + keyLen);
            long ctr = 0, gcm = 0;
            for (int i = 0; i < 40; i++) {
                int len = R.nextInt(i < 35 ? 100 : 5000);
                byte[] plain = Arrays.copyOfRange(data, 200 + i, 200 + i + len);
                Cipher c = Cipher.getInstance("AES/CTR/NoPadding");
                c.init(Cipher.ENCRYPT_MODE, new SecretKeySpec(key, "AES"), new IvParameterSpec(Arrays.copyOfRange(data, i, i + 16)));
                byte[] first = c.update(plain, 0, len / 3);
                byte[] rest = c.doFinal(plain, len / 3, len - len / 3);
                ctr = 31 * ctr + Arrays.hashCode(first) + Arrays.hashCode(rest);
                Cipher g = Cipher.getInstance("AES/GCM/NoPadding");
                GCMParameterSpec spec = new GCMParameterSpec(128, Arrays.copyOfRange(data, 1000 + i, 1012 + i));
                g.init(Cipher.ENCRYPT_MODE, new SecretKeySpec(key, "AES"), spec);
                g.updateAAD(data, i, i);
                byte[] enc = g.doFinal(plain);
                gcm = 31 * gcm + Arrays.hashCode(enc);
                g.init(Cipher.DECRYPT_MODE, new SecretKeySpec(key, "AES"), spec);
                g.updateAAD(data, i, i);
                if (!Arrays.equals(g.doFinal(enc), plain)) p("GCM roundtrip FAIL", i);
                enc[enc.length - 1 - (i % Math.max(1, Math.min(16, enc.length)))] ^= 1;
                g.init(Cipher.DECRYPT_MODE, new SecretKeySpec(key, "AES"), spec);
                g.updateAAD(data, i, i);
                try { g.doFinal(enc); p("GCM accepted a changed tag", i); }
                catch (javax.crypto.AEADBadTagException e) { gcm++; }
            }
            p("AES-" + keyLen * 8, ctr + " " + gcm);
        }
    }
}
