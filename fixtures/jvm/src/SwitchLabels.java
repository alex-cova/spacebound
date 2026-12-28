import java.util.List;

public class SwitchLabels {
    enum Color { RED, GREEN, BLUE }

    sealed interface Card permits Suit, Joker {}

    enum Suit implements Card { CLUBS, HEARTS }

    enum Joker implements Card { ONE, TWO }

    record Pair(Object a, Object b) {}

    static String text(String s, int limit) {
        return switch (s) {
            case "a" -> "first";
            case "b" -> "second";
            case String t when t.length() > limit -> "long " + t;
            case String t -> "other " + t;
        };
    }

    static String number(Integer n) {
        return switch (n) {
            case 1 -> "one";
            case 2 -> "two";
            case Integer i when i > 100 -> "big " + i;
            case Integer i -> "some " + i;
        };
    }

    static String letter(Character c) {
        return switch (c) {
            case 'x' -> "ex";
            case Character d when Character.isDigit(d) -> "digit";
            case Character d -> "letter " + d;
        };
    }

    static String color(Color c, boolean dark) {
        return switch (c) {
            case RED -> "red";
            case Color d when dark -> "dark " + d;
            case GREEN -> "green";
            case BLUE -> "blue";
        };
    }

    static String card(Card c) {
        return switch (c) {
            case Suit.CLUBS -> "clubs";
            case Joker.ONE -> "one";
            case Suit s -> "suit " + s;
            case Joker j -> "joker " + j;
        };
    }

    static String any(Object o) {
        return switch (o) {
            case null -> "null";
            case int[] a when a.length > 2 -> "ints " + a.length;
            case int[] a -> "few " + a.length;
            case String[][] a -> "table " + a.length;
            case Pair(String a, Pair(Integer b, var c)) when b > 1 -> "deep " + a + b + c;
            case Pair(Pair p, Object q) -> "left " + p + q;
            case Pair(var a, var b) -> "pair " + a + b;
            case List<?> l when l.isEmpty() -> "empty";
            case Color c when c == Color.BLUE -> "blue";
            case Color.RED -> "red";
            case Enum<?> e -> "enum " + e;
            case CharSequence s -> "text " + s;
            default -> o.getClass().getSimpleName();
        };
    }

    public static void main(String[] args) {
        for (var s : List.of("a", "b", "cc", "ccccc")) System.out.println(text(s, 3));
        for (var n : List.of(1, 2, 3, 1000)) System.out.println(number(n));
        for (var c : List.of('x', '4', 'y')) System.out.println(letter(c));
        for (var c : Color.values()) System.out.println(color(c, false) + " " + color(c, true));
        for (var c : List.of(Suit.CLUBS, Suit.HEARTS, Joker.ONE, Joker.TWO)) System.out.println(card((Card) c));
        Object[] all = {null, new int[3], new int[1], new String[2][], new Pair("s", new Pair(2, 3L)), new Pair(new Pair(1, 2), 3),
            new Pair("s", new Pair(1, 3L)), new Pair(null, null), List.of(), List.of(1), Color.BLUE, Color.RED, Color.GREEN, Suit.CLUBS,
            new StringBuilder("b"), "c", 4.5};
        for (var o : all) System.out.println(any(o));
        try {
            color(null, true);
        } catch (NullPointerException e) {
            System.out.println("NullPointerException");
        }
        try {
            text(null, 1);
        } catch (NullPointerException e) {
            System.out.println("NullPointerException");
        }
    }
}
