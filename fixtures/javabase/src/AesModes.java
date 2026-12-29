import java.util.Arrays;
import java.util.Random;
import javax.crypto.Cipher;
import javax.crypto.spec.GCMParameterSpec;
import javax.crypto.spec.IvParameterSpec;
import javax.crypto.spec.SecretKeySpec;

/**
 * AES in counter mode and GCM, whose inner loops are the runtime's: every key length, pieces of every
 * size up to several groups of blocks, offsets into arrays, and a counter that carries into all bytes.
 */
public class AesModes {
    private static long hash;

    private static void add(byte[] bytes) {
        hash = 31 * hash + Arrays.hashCode(bytes);
    }

    public static void main(String[] args) throws Exception {
        Random random = new Random(7);
        for (int bits : new int[] {128, 192, 256}) {
            byte[] raw = new byte[bits / 8];
            random.nextBytes(raw);
            SecretKeySpec key = new SecretKeySpec(raw, "AES");
            byte[] data = new byte[700];
            random.nextBytes(data);

            Cipher counter = Cipher.getInstance("AES/CTR/NoPadding");
            for (int length = 0; length <= 200; length++) {
                byte[] iv = new byte[16];
                random.nextBytes(iv);
                if (length % 3 == 0) {
                    Arrays.fill(iv, 0, 16, (byte) -1);
                    iv[15] = (byte) (-1 - length % 5);
                }
                counter.init(Cipher.ENCRYPT_MODE, key, new IvParameterSpec(iv));
                add(counter.doFinal(data, length % 11, length));
            }
            // One stream in pieces, so that blocks are spent in part.
            counter.init(Cipher.ENCRYPT_MODE, key, new IvParameterSpec(new byte[16]));
            for (int at = 0, piece = 1; at + piece <= data.length; at += piece, piece = (piece * 7 + 3) % 97 + 1) {
                byte[] out = new byte[piece + 5];
                counter.update(data, at, piece, out, 5);
                add(out);
            }

            Cipher gcm = Cipher.getInstance("AES/GCM/NoPadding");
            for (int length = 0; length <= 300; length++) {
                byte[] iv = new byte[length % 7 == 0 ? 16 : 12];
                random.nextBytes(iv);
                gcm.init(Cipher.ENCRYPT_MODE, key, new GCMParameterSpec(128, iv));
                gcm.updateAAD(data, 0, length % 77);
                byte[] sealed = gcm.doFinal(data, length % 13, length);
                add(sealed);
                gcm.init(Cipher.DECRYPT_MODE, key, new GCMParameterSpec(128, iv));
                gcm.updateAAD(data, 0, length % 77);
                add(gcm.doFinal(sealed));
                sealed[length % sealed.length] ^= 1;
                gcm.init(Cipher.DECRYPT_MODE, key, new GCMParameterSpec(128, iv));
                gcm.updateAAD(data, 0, length % 77);
                try {
                    gcm.doFinal(sealed);
                    System.out.println("accepted a changed text");
                } catch (javax.crypto.AEADBadTagException e) {
                    hash++;
                }
            }
            byte[] large = new byte[100_003];
            random.nextBytes(large);
            gcm.init(Cipher.ENCRYPT_MODE, key, new GCMParameterSpec(128, new byte[12]));
            add(gcm.doFinal(large));
            System.out.println(bits + " " + Long.toHexString(hash));
        }
    }
}
