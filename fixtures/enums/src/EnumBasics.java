import java.util.ArrayList;
import java.util.HashMap;
import java.util.List;
import java.util.Map;

/** Names, ordinals, valueOf, and Enum-typed calls. */
public class EnumBasics {
    enum Color { RED, GREEN, BLUE }

    enum Op {
        ADD("+") {
            int apply(int a, int b) { return a + b; }
        },
        MUL("*") {
            int apply(int a, int b) { return a * b; }
        };

        final String symbol;
        final int weight;

        Op(String symbol) {
            this.symbol = symbol;
            this.weight = ordinal() + 10;
        }

        abstract int apply(int a, int b);

        @Override
        public String toString() { return name() + symbol; }
    }

    static String pick(Color c) {
        switch (c) {
            case RED: return "r";
            case GREEN: return "g";
            default: return "other";
        }
    }

    public static void main(String[] args) {
        for (Color c : Color.values()) {
            System.out.println(c.name() + " " + c.ordinal() + " " + c + " " + pick(c));
        }
        System.out.println(Color.valueOf("GREEN") == Color.GREEN);
        System.out.println(Enum.valueOf(Color.class, "BLUE").name());
        for (Op op : Op.values()) {
            System.out.println(op + " " + op.name() + " " + op.ordinal() + " " + op.weight
                + " " + op.symbol + " " + op.apply(3, 4));
        }
        System.out.println(Op.valueOf("MUL").apply(5, 6));
        System.out.println(Op.ADD.getDeclaringClass() == Op.class);
        System.out.println(Color.RED.compareTo(Color.BLUE));
        System.out.println(Color.RED.equals(Color.RED) + " " + Color.RED.equals(Color.BLUE));

        Object o = Color.GREEN;
        System.out.println(o.toString() + " " + (o instanceof Enum) + " " + (o instanceof Comparable));
        Enum<?> e = Color.BLUE;
        System.out.println(e.name() + " " + e.ordinal() + " " + e);

        Map<Color, String> names = new HashMap<>();
        names.put(Color.RED, "warm");
        names.put(Color.BLUE, "cool");
        System.out.println(names.get(Color.RED) + " " + names.get(Color.BLUE) + " " + names.get(Color.GREEN));
        List<Color> list = new ArrayList<>();
        list.add(Color.BLUE);
        list.add(Color.RED);
        System.out.println(list + " " + list.indexOf(Color.RED) + " " + list.contains(Color.GREEN));

        try {
            Color.valueOf("PINK");
        } catch (IllegalArgumentException ex) {
            System.out.println(ex.getMessage());
        }
        try {
            Color.valueOf(null);
        } catch (NullPointerException ex) {
            System.out.println(ex.getMessage());
        }
    }
}
