import java.util.BitSet;
import java.util.EnumMap;
import java.util.EnumSet;
import java.util.Map;
import java.util.StringTokenizer;

/** Bit sets, tokenizers, and sets and maps of enum constants. */
public class SmallCollections {
    enum Color {
        RED,
        GREEN {
            @Override
            String label() {
                return "g";
            }
        },
        BLUE;

        String label() {
            return name();
        }
    }

    enum Empty {}

    public static void main(String[] args) {
        BitSet bits = new BitSet();
        bits.set(3);
        bits.set(70, 75);
        bits.flip(72);
        BitSet other = (BitSet) bits.clone();
        other.clear(3);
        System.out.println(bits + " " + other + " " + bits.cardinality() + " " + bits.length());
        System.out.println(
                bits.nextClearBit(70) + " " + bits.previousSetBit(69) + " " + bits.hashCode());
        bits.and(other);
        System.out.println(bits.equals(other) + " " + bits.intersects(other));

        StringTokenizer tokens = new StringTokenizer("a, b;c", ",; ", true);
        System.out.print(tokens.countTokens());
        while (tokens.hasMoreTokens()) {
            System.out.print("[" + tokens.nextToken() + "]");
        }
        System.out.println();

        EnumSet<Color> colors = EnumSet.range(Color.GREEN, Color.BLUE);
        EnumSet<Color> copy = colors.clone();
        copy.add(Color.RED);
        copy.remove(Color.GREEN);
        System.out.println(colors + " " + copy + " " + colors.contains(Color.RED));
        System.out.println(EnumSet.complementOf(copy) + " " + EnumSet.allOf(Empty.class));
        EnumMap<Color, Integer> counts = new EnumMap<>(Color.class);
        counts.put(Color.BLUE, 2);
        counts.put(Color.RED, 1);
        counts.merge(Color.BLUE, 5, Integer::sum);
        for (Map.Entry<Color, Integer> entry : counts.entrySet()) {
            System.out.println(entry.getKey().label() + " " + entry.getValue());
        }
        System.out.println(counts.clone().equals(counts) + " " + counts.containsKey(Color.GREEN));
        System.out.println(Color.class.getEnumConstants().length + " " + Color.values()[1].label());
        System.out.println(String.class.getEnumConstants() == null);
        try {
            counts.put(null, 1);
        } catch (NullPointerException e) {
            System.out.println("no null keys");
        }
    }
}
