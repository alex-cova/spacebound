import java.util.HashSet;
import java.util.List;
import java.util.Set;

/** What the compiler generates for records, with components of every type. */
public class RecordValues {
    record All(boolean z, byte b, char c, short s, int i, long j, float f, double d, String text, Object other) {}

    record Real(float f, double d) {}

    record Flag(boolean on) {}

    record Empty() {}

    static All all(long j) {
        return new All(true, (byte) -3, 'x', (short) -400, 7, j, 1.5f, -2.25, "t", null);
    }

    public static void main(String[] args) {
        All one = all(1L << 40);
        System.out.println(one + " " + one.hashCode());
        System.out.println(one.equals(all(1L << 40)) + " " + one.equals(all(1)) + " " + one.equals(null) + " " + one.equals("t"));
        System.out.println(new Flag(true) + " " + new Flag(false) + " " + new Flag(true).hashCode() + " " + new Flag(false).hashCode());
        System.out.println(new Flag(true).equals(new Flag(false)) + " " + new Empty() + " " + new Empty().equals(new Empty()) + " " + new Empty().hashCode());
        float[] floats = {0f, -0f, Float.NaN, Float.intBitsToFloat(0x7fc00001), Float.MAX_VALUE};
        double[] doubles = {0, -0.0, Double.NaN, Double.longBitsToDouble(0x7ff8000000000001L), Double.MIN_VALUE};
        for (int i = 0; i < floats.length; i++) {
            for (int k = 0; k < floats.length; k++) {
                System.out.print(new Real(floats[i], 1).equals(new Real(floats[k], 1)) + "/"
                    + new Real(1, doubles[i]).equals(new Real(1, doubles[k])) + " ");
            }
            Real real = new Real(floats[i], doubles[i]);
            System.out.println(real + " " + real.hashCode());
        }
        Set<Object> seen = new HashSet<>(List.of(one, new Flag(true), new Real(1, 2)));
        System.out.println(seen.contains(all(1L << 40)) + " " + seen.contains(new Flag(false)) + " " + seen.contains(new Real(1, 2)));
        System.out.println(new All(false, (byte) 0, '\n', (short) 0, 0, -1, 0, 0, null, new Flag(true)));
    }
}
