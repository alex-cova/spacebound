import java.util.*;
import java.util.concurrent.Callable;
import shapes.*;

/** What the program Objects in fixtures/swift/app does through the library, on the JVM. */
public class CheckObjects {
    static void show(String name, Callable<Object> call) {
        try {
            System.out.println(name + " " + call.call());
        } catch (Throwable e) {
            System.out.println(name + " threw " + e.getClass().getName() + ": " + e.getMessage());
        }
    }
    static String list(Object... parts) { return Arrays.deepToString(parts); }

    @SuppressWarnings("unchecked")
    public static void main(String[] args) {
        // Classes, constructors and fields.
        show("square", () -> new Square(3));
        show("bad", () -> new Square(-1));
        show("bad size", () -> { try { return new Square(-7); } catch (BadSize e) { return e.size(); } });
        show("circle", () -> list(new Circle(2), new Circle(), new Circle("1.5")));
        show("no number", () -> new Circle("x"));
        show("constants", () -> list(Shape.CORNERS, Shape.KIND, Shape.UNIT, Named.PREFIX));
        show("made", () -> { int before = Shape.made; new Square(1); return Shape.made - before; });
        show("fields", () -> {
            Square s = new Square(4);
            String none = s.label;
            s.label = "läbel"; s.weight *= 2; s.next = new Circle(3);
            s.marks[0] = 5;
            return list(none, s.label, s.weight, s.next, s.side, s.next.next);
        });
        show("marks", () -> { Square s = new Square(4); int[] was = s.marks; s.marks = new int[] {7, 8, 9}; return list(was, s.marks); });

        // The method of the object's class, whatever Swift has.
        show("virtual", () -> { Shape s = Shape.of(5); return list(s.name(), s.area(), s.title(), s instanceof Square); });
        show("hidden", () -> { Shape s = Shape.hidden(); return list(s.name(), s.area(), s.getClass().getName(), s instanceof Circle); });
        show("copy", () -> { Circle c = new Circle(2); Circle copy = c.copy(); return list(copy, copy == c, copy.equals(c), new Square(1).equals(c)); });
        show("copied", () -> { Shape c = new Circle(2); return c.copy() == c; });
        show("static", () -> list(Shape.of(2), Circle.of(2)));
        show("interface", () -> { Named n = Named.of("cat"); return list(n.name(), n.title(), n instanceof Shape); });
        show("as named", () -> { Named n = new Square(2); return list(n.title(), n instanceof Square); });
        show("overloads", () -> { AnyKind any = new AnyKind(); return list(any.kind(new Square(1)), any.kind((Shape) new Circle(1)), new AnyKind((Shape) new Circle(1)).made, new AnyKind(new Square(1)).made); });
        show("compare", () -> list(new Square(2).compareTo(new Circle(9)), new Square(1).hashCode() == new Square(1).hashCode()));
        show("nobody", () -> Values.nobody());

        // Member classes and enums.
        show("enum", () -> list(Shape.Style.valueOf("DOTTED"), Shape.Style.DOTTED.sign(), Shape.Style.PLAIN.sign(), Shape.Style.DOTTED.ordinal(), Shape.Style.values()));
        show("no constant", () -> Shape.Style.valueOf("NONE"));
        show("same constant", () -> Shape.Style.valueOf("PLAIN") == Shape.Style.PLAIN);
        show("builder", () -> new Shape.Builder().add("a").style(Shape.Style.DOTTED).add("b").add(new StringBuilder("c").toString()).build());
        show("hiding", () -> new Shape.Data.Circle().outer(new Circle(4)));

        // Arrays.
        show("booleans", () -> list(Values.flip(new boolean[] {true, false})));
        show("shorts", () -> list(Values.shorts((short) -1, (short) 300)));
        show("chars", () -> { StringBuilder out = new StringBuilder(); for (char c : Values.chars("aé\uD83C")) out.append((int) c).append(' '); return out; });
        show("sum", () -> list(Values.sum(1, 2, 3), Values.sum()));
        show("null sum", () -> Values.sum((int[]) null));
        show("longs", () -> list(Values.longs(3), Values.longs(0)));
        show("floats", () -> list(Values.floats(1.5f, -0.25f)));
        show("doubles", () -> list(Values.doubles(new double[] {0.1}), Values.doubles(null)));
        show("pieces", () -> list((Object) Values.pieces(new byte[] {1, 2}, null, new byte[0])));
        show("grid", () -> list((Object) Values.grid(new int[][] {{1, 2}, null})));
        show("split", () -> list((Object) Values.split("a,ü,c")));
        show("join", () -> list(Values.join("a", null), Values.join(), Values.join((String[]) null)));
        show("sorted", () -> list((Object) Values.sorted(new Square(3), new Circle(1), new Square(1))));
        show("sorted null", () -> Values.sorted(new Square(3), null));
        show("objects", () -> { StringBuilder out = new StringBuilder(); for (Object o : Values.objects()) out.append(o == null ? "null" : o instanceof int[] ? "[I" : o.getClass().getName() + " " + o).append(", "); return out; });

        // Values as objects.
        show("describe", () -> Values.describe("text", true, (byte) 1, 'A', (short) 2, 3, 4L, 0.5f, 0.25, new Square(2), null));
        show("described lists", () -> Values.describe(List.of("a", "b"), List.of(), Map.of("k", 1)));
        show("nothing", () -> list(Values.describe(), Values.describe((Object[]) null)));
        show("same", () -> list(Values.same("t"), Values.same(5), Values.same(null), Values.same(1.5), Values.same('x') instanceof Character));
        show("exactly", () -> list(Values.same(5) instanceof Long, Values.same(5) instanceof Integer));
        show("boxes", () -> list(Values.half(8), Values.half(7), Values.half(null), Values.not(false), Values.not(null), Values.boxes(1, null)));
        show("length", () -> Values.length("five!"));
        show("larger", () -> list(Values.larger("a", "b"), Values.larger(3, 2)));
        show("mixed", () -> Values.larger((Comparable) "a", (Comparable) (Object) 1));

        // Collections.
        show("words", () -> list(Values.words("x y z"), Values.words("")));
        show("live list", () -> { List<String> w = Values.words("a b"); w.add("c"); w.remove("a"); return list(w, w.size(), w.get(1), w.contains("b"), w.indexOf("q")); });
        show("out of bounds", () -> Values.words("a b").get(2));
        show("shapes", () -> Values.shapes(3));
        show("iterator", () -> { int n = 0; for (Iterator<Shape> i = Values.shapes(4).iterator(); i.hasNext();) if (i.next() instanceof Circle) n++; return n; });
        show("lengths", () -> Values.lengths(List.of("one", "three")));
        show("live map", () -> { Map<String, Integer> m = Values.lengths(List.of("one")); m.put("two", 2); return list(m, m.get("two"), m.get("no"), m.containsKey("one"), m.size()); });
        show("map", () -> Values.show(Map.of("a", List.of(1, 2), "b", List.of())));
        show("kinds", () -> list(Values.kind(new ArrayList<>(List.of("a"))), Values.kind(new LinkedHashSet<>(List.of(1)))));
        show("styles", () -> Values.styles());
        show("total", () -> Values.total(List.of(new Square(2), new Circle(1))));
        show("range", () -> { List<Integer> all = new ArrayList<>(); for (int i : new Range(3, 6)) all.add(i); return all; });
        show("own list", () -> { Words w = new Words("b", "a"); w.add("c"); return list(w.joined(), w.size(), w, Values.length(w.get(0))); });
        System.out.println("---");
        System.out.println("objects ok");
    }
}
