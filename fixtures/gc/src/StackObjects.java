import java.util.ArrayList;
import java.util.Collection;
import java.util.ConcurrentModificationException;
import java.util.Iterator;
import java.util.LinkedList;
import java.util.List;
import java.util.HashMap;
import java.util.Map;
import java.util.TreeMap;
import java.util.function.Consumer;
import java.util.function.IntSupplier;
import java.util.function.Supplier;

/** Objects that never leave their method, and those that only seem to stay. */
public class StackObjects {
    static final class Vec {
        final double x, y;
        Vec(double x, double y) { this.x = x; this.y = y; }
        Vec plus(Vec o) { return new Vec(x + o.x, y + o.y); }
        Vec minus(Vec o) { return new Vec(x - o.x, y - o.y); }
        Vec times(double k) { return new Vec(x * k, y * k); }
        Vec clamp(double most) {
            double size = Math.sqrt(x * x + y * y);
            return size <= most ? this : times(most / size);
        }
        Vec orNull(boolean wanted) { return wanted ? new Vec(y, x) : null; }
        double dot(Vec o) { return x * o.x + y * o.y; }
        static Vec of(double both) { return new Vec(both, both); }
        static Vec twice(double both) { return of(both).plus(of(both)); }
    }

    /** Fields that its constructor leaves alone. */
    static final class Cell {
        int count;
        long total;
        byte small;
        boolean seen;
        String text;
        int[] numbers;
        Cell next;
        Cell add(int n) { count++; total += n; small += (byte) n; return this; }
        Cell name(String s) { text = text == null ? s : text + s; return this; }
    }

    static class Leaky {
        static Leaky last;
        final int id;
        Leaky(int id) { this.id = id; if (id % 2 == 0) last = this; }
    }

    static class Checked {
        final int value;
        Checked(int value) {
            if (value % 3 == 0) throw new IllegalArgumentException("bad " + value);
            this.value = value;
        }
        static Checked make(int value) { return new Checked(value); }
    }

    static class Range implements IntSupplier {
        int at;
        final int end;
        final String name;
        Range(int at, int end, String name) { this.at = at; this.end = end; this.name = name; }
        boolean hasNext() { return at < end; }
        int next() { return at++; }
        @Override public int getAsInt() { return next(); }
    }

    static class Holder {
        Object kept;
        void keep(Object o) { kept = o; }
        static int peek(Object o) { return o instanceof Cell c ? c.count : -1; }
    }

    static Object shared;
    static final List<Object> list = new ArrayList<>();

    static double walk(int n) {
        Vec at = new Vec(0, 0);
        Vec step = new Vec(1, 0.5);
        for (int i = 0; i < n; i++) {
            at = at.plus(step.times(i % 3)).minus(step);
            if (at.x < -5) at = at.times(-1);
        }
        Vec last = new Vec(3, 4);
        for (int i = 0; i < 5; i++) last = last.times(i + 0.5);
        for (int i = 0; i < 5; i++) last = last.plus(last);
        return at.dot(Vec.twice(0.5)) + last.x;
    }

    static double lag(int n) {
        Vec before = new Vec(0, 0);
        Vec at = new Vec(1, 1);
        double sum = 0;
        for (int i = 0; i < n; i++) {
            Vec next = at.plus(before).clamp(100);
            before = at;
            at = next;
            sum += before.x - at.y;
        }
        return sum;
    }

    static int swap(int n) {
        Cell a = new Cell().add(1);
        Cell b = new Cell().add(2);
        int sum = 0;
        for (int i = 0; i < n; i++) {
            Cell c = new Cell();
            c.count = a.count + i;
            a = b;
            b = c;
            sum = sum * 31 + a.count + b.count + (a == b ? 1000 : 0);
        }
        return sum;
    }

    static String fresh(int n) {
        StringBuilder out = new StringBuilder();
        for (int i = 0; i < n; i++) {
            Cell c = new Cell();
            out.append(c.count).append(c.total).append(c.small).append(c.seen).append(c.text)
                .append(c.numbers == null).append(c.next == null).append(' ');
            c.add(i).add(3).name("t" + i).name("!");
            c.seen = true;
            c.numbers = new int[] {i, i + 1};
            c.next = c;
            out.append(c.count).append(c.total).append(c.text).append(c.numbers[1]).append(c.next == c).append('\n');
        }
        return out.toString();
    }

    static int chain(int n) {
        int sum = 0;
        for (int i = 0; i < n; i++) {
            Cell c = new Cell().add(i).add(i + 1).name("a");
            Cell d = c.name("b");
            sum += (int) c.total + d.text.length() + (c == d ? 1 : 0) + Holder.peek(c);
        }
        return sum;
    }

    static String caught(int n) {
        StringBuilder out = new StringBuilder();
        Checked last = null;
        for (int i = 0; i < n; i++) {
            try {
                last = i % 2 == 0 ? Checked.make(i) : new Checked(i);
            } catch (IllegalArgumentException e) {
                out.append(e.getMessage()).append('/').append(last == null ? -1 : last.value).append(' ');
            } finally {
                out.append(last == null ? "none" : "" + last.value).append(',');
            }
        }
        return out.toString();
    }

    static int leaks(int n) {
        int sum = 0;
        for (int i = 0; i < n; i++) {
            Leaky one = new Leaky(i);
            sum += one.id + Leaky.last.id;
        }
        return sum;
    }

    static String nulls() {
        Vec v = new Vec(1, 2);
        Vec yes = v.orNull(true);
        Vec no = v.orNull(false);
        String text = yes.x + " " + (no == null);
        for (int i = 0; i < 4; i++) {
            Vec next = v.orNull(i != 2);
            if (next != null) v = next;
            text += " " + v.x;
        }
        try {
            return text + no.x;
        } catch (NullPointerException e) {
            return text + " null";
        }
    }

    static int ranges(int n) {
        int sum = 0;
        for (Range r = new Range(0, n, "r" + n); r.hasNext(); ) {
            int i = r.next();
            for (Range s = new Range(i, i + 3, r.name); s.hasNext(); ) sum += s.next() * s.name.length();
        }
        return sum;
    }

    static int down(int depth, Cell from) {
        Cell here = new Cell();
        here.count = from.count + depth;
        here.text = "d" + depth;
        if (depth == 0) return here.count;
        int below = down(depth - 1, here);
        return below + here.count + here.text.length();
    }

    static Cell build(int depth) {
        if (depth == 0) return new Cell();
        return build(depth - 1).add(depth);
    }

    static Cell either(int n) {
        Cell a = new Cell().add(n);
        Cell b = new Cell().add(a.count + 10);
        return n % 2 == 0 ? a : b;
    }

    static Cell unlucky(int id) {
        Cell c = new Cell().add(id);
        if (id > 0) throw new Carrier(c);
        return null;
    }

    static class Carrier extends RuntimeException {
        final Cell cell;
        Carrier(Cell cell) { this.cell = cell; }
    }

    static String again(int n) {
        String out = "";
        Checked last = new Checked(1);
        for (int i = 4; i < n; i += 2) {
            try {
                last = new Checked(i);
            } catch (IllegalArgumentException e) {
                out += last.value + " ";
            }
        }
        return out + last.value;
    }

    record Point(int x, String name) { }

    static class Id implements Comparable<Id> {
        final int id;
        Id(int id) { this.id = id; }
        @Override public int hashCode() { return id % 4; }
        @Override public boolean equals(Object o) { return o instanceof Id i && i.id == id; }
        @Override public int compareTo(Id o) { return Integer.compare(id, o.id); }
    }

    /** Looks up keys that the maps do not keep, and puts some that they do. */
    static String keys(int n) {
        Map<Object, Integer> byHash = new HashMap<>();
        Map<Id, Integer> inOrder = new TreeMap<>();
        for (int i = 0; i < n; i++) {
            byHash.put(new Id(i * 2), i);
            byHash.put(new Point(i * 3, "p"), i);
            inOrder.put(new Id(i * 5), i);
        }
        litter(10);
        int sum = 0;
        for (int i = 0; i < 6 * n; i++) {
            Integer a = byHash.get(new Id(i));
            Integer b = byHash.get(new Point(i, "p"));
            Integer c = inOrder.get(new Id(i));
            sum += (a == null ? 0 : a) + (b == null ? 0 : b) + (c == null ? 0 : c);
            if (byHash.containsKey(new Cell())) sum = -1;
        }
        return sum + " " + new Point(1, "q") + " " + new Point(2, "r").equals(new Point(2, "r"));
    }

    static String kind(Object o) {
        return switch (o) {
            case Point(int x, String name) when x > 1 -> "point " + x + name;
            case Point p -> "small " + p.name();
            case Id i -> "id " + i.id;
            default -> "other";
        };
    }

    static Object pass(Object o) { return o; }

    /** Each case has an object of its own, that leaves in its own way. */
    static Object kept(int how, int id) throws Exception {
        switch (how) {
            case 0: { Cell c = new Cell().add(id); shared = c; return null; }
            case 1: { Cell c = new Cell().add(id); list.add(c); return null; }
            case 2: { Cell c = new Cell().add(id); Holder h = new Holder(); h.keep(c); return h.kept; }
            case 3: { Cell c = new Cell().add(id); Object[] array = {null, c}; return array[1]; }
            case 4: { Cell c = new Cell().add(id); Supplier<Cell> s = () -> c.add(100); return s; }
            case 5: {
                Cell c = new Cell().add(id);
                Object[] seen = new Object[1];
                Thread t = new Thread(() -> seen[0] = c.add(7));
                t.start();
                t.join();
                return seen[0];
            }
            case 6: { Cell c = new Cell().add(id); synchronized (c) { c.count += 5; } return c.count; }
            case 7: { Cell c = new Cell().add(id); Cell d = new Cell(); d.next = c; return d.next; }
            case 8: { IntSupplier s = new Range(id, id + 2, "s"); return s.getAsInt() + s.getAsInt(); }
            case 9: { Cell c = new Cell().add(id); return pass(pass(c)); }
            case 10: try { return unlucky(id); } catch (Carrier e) { return e.cell; }
            case 11: { Cell c = new Cell().add(id); return List.of(c); }
            case 12: { Cell c = new Cell().add(id); Consumer<Cell> keeper = x -> shared = x; keeper.accept(c); return shared; }
            default: {
                Cell c = new Cell().add(id);
                return c.equals(new Cell()) + " " + c.equals(c) + " " + (c.hashCode() == c.hashCode()) + " " + c.getClass().getSimpleName();
            }
        }
    }

    interface Shape {
        double area();
        default Shape self() { return this; }
        default String text() { return "shape " + area(); }
    }

    static class Square implements Shape {
        final double side;
        static int made;
        Square(double side) { this.side = side; made++; }
        public double area() { return side * side; }
        @Override public int hashCode() { return (int) side; }
        @Override public boolean equals(Object o) { return o instanceof Square s && s.side == side; }
    }

    static class Remembered extends Square {
        static Shape last;
        Remembered(double side) { super(side); }
        @Override public double area() { last = this; return super.area() + 1; }
        @Override public Shape self() { return last == null ? this : last; }
    }

    static double measure(Shape shape) { return shape.area() + shape.self().area(); }

    static boolean sameHash(Object o) { return o.hashCode() == o.hashCode() && o.equals(o) && o.toString().equals(o.toString()); }

    static String shapes() {
        double sum = 0;
        for (int i = 0; i < 5; i++) {
            Shape a = new Square(i);
            Shape b = new Remembered(i + 0.5);
            sum += measure(a) + measure(b) + a.self().area() + a.hashCode() + (a.equals(new Square(i)) ? 10 : 0);
            Cell plain = new Cell();
            sum += sameHash(plain) && sameHash(a) ? 1 : 0;
            litter(3);
            sum += Remembered.last.area();
        }
        return sum + " " + new Square(3).text() + " " + Square.made;
    }

    static Iterator<Integer> open;

    static int each(Collection<Integer> numbers, Iterable<Integer> others) {
        int sum = 0;
        for (int n : numbers) {
            for (int m : others) {
                if (m > n) break;
                sum += n * m;
            }
            for (Iterator<Integer> it = numbers.iterator(); it.hasNext(); ) sum += it.next() == n ? 1 : 0;
        }
        return sum;
    }

    static String lists() {
        List<Integer> a = new ArrayList<>();
        List<Integer> b = new LinkedList<>();
        for (int i = 0; i < 12; i++) { a.add(i * 100); b.add(i * 90); }
        String out = each(a, b) + " " + each(b, a) + " " + each(List.of(1, 2, 3), a);
        open = a.iterator();
        open.next();
        litter(5);
        out += " " + open.next();
        try {
            for (int n : a) if (n == 300) a.remove((Integer) n);
        } catch (ConcurrentModificationException e) {
            out += " changed " + a.size();
        }
        Iterator<Integer> it = a.iterator();
        int sum = 0;
        while (it.hasNext()) {
            int n = it.next();
            if (n % 200 == 0) it.remove(); else sum += n;
            if (n == 700) it = b.iterator();
        }
        try {
            it.next();
        } catch (java.util.NoSuchElementException e) {
            out += " end";
        }
        return out + " " + sum + " " + a;
    }

    static int total(Object o) { return o instanceof Cell c ? c.count * 1000 + (int) c.total : -1; }

    /** Overwrites what earlier calls left on the stack, and in the heap. */
    static int litter(int depth) {
        Cell c = new Cell().add(depth * 7 + 3).name("litter");
        byte[] some = new byte[500 + depth];
        return depth == 0 ? some.length : litter(depth - 1) + (int) c.total + some[depth];
    }

    public static void main(String[] args) throws Exception {
        System.out.println(walk(1000));
        System.out.println(lag(500));
        System.out.println(swap(100));
        System.out.print(fresh(4));
        System.out.println(chain(50));
        System.out.println(caught(10));
        System.out.println(leaks(9));
        System.out.println(nulls());
        System.out.println(ranges(20));
        System.out.println(down(200, new Cell()));
        Cell built = build(30);
        System.out.println(litter(20));
        System.out.println(built.count + " " + built.total);
        for (int i = 0; i < 4; i++) System.out.println(either(i).count + " " + either(i).total);
        for (int how = 0; how < 14; how++) {
            Object o = kept(how, how * 3);
            litter(40);
            if (o instanceof Supplier<?> s) o = s.get();
            if (o instanceof List<?> l) o = l.get(0);
            System.out.println(how + " " + (o instanceof Cell ? "" + total(o) : o));
        }
        System.out.println(again(15));
        System.out.println(keys(40));
        System.out.println(kind(new Point(5, "a")) + ", " + kind(new Point(0, "b")) + ", " + kind(new Id(3)) + ", " + kind(new Cell()));
        System.out.println(shapes());
        System.out.println(lists());
        System.out.println(total(shared) + " " + total(list.get(0)));
        long sum = 0;
        for (int i = 0; i < 20000; i++) {
            Cell c = new Cell().name("n" + i);
            c.numbers = new int[i % 50 + 1];
            c.numbers[i % 50] = i;
            litter(2);
            sum += c.numbers[i % 50] + c.text.length();
        }
        System.out.println(sum);
    }
}
