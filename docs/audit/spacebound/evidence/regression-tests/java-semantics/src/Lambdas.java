// Lambdas and method references: non-capturing, capturing locals of every type
// (including long/double two-slot values), capturing this and outer fields, method
// refs of every kind (static, bound, unbound, constructor, array constructor, super::,
// this::, varargs), boxing/widening adaptations, default methods on functional
// interfaces, recursion through a field, exceptions through lambdas, generic bridges.
import java.util.*;
import java.util.function.*;

public class Lambdas {
    static void p(String k, Object v) { System.out.println(k + " = " + v); }
    int field = 10;
    static int sfield = 20;
    static IntUnaryOperator fact;
    static { fact = n -> n <= 1 ? 1 : n * fact.applyAsInt(n - 1); }

    static class Base { String hello() { return "Base.hello"; } }
    static class Derived extends Base {
        @Override String hello() { return "Derived.hello"; }
        Supplier<String> viaSuper() { return super::hello; }
        Supplier<String> viaThis() { return this::hello; }
    }
    static class Box<T> { T v; Box(T v) { this.v = v; } T get() { return v; } public String toString() { return "Box(" + v + ")"; } }
    static class Counter { int n; void inc() { n++; } }
    interface TriFunction<A, B, C, R> { R apply(A a, B b, C c); }
    interface Shouter { String shout(String s); default Shouter twice() { return s -> shout(shout(s)); } }
    @FunctionalInterface interface Thrower { void run() throws Exception; }
    static String join(String sep, String... parts) { return String.join(sep, parts); }
    static long widen(int x) { return x * 3L; }
    static int sum3(int a, int b, int c) { return a + b + c; }

    Supplier<String> captureThis() { return () -> "field=" + field + " sfield=" + sfield; }
    Function<Integer, Integer> captureMixed(long l, double d, char c, boolean b, byte by, short sh, float f) {
        String s = "s";
        int[] arr = {1};
        return x -> { arr[0] += x; return (int) (x + l + d + c + (b ? 1 : 0) + by + sh + f + s.length() + arr[0] + field); };
    }

    public static void main(String[] args) throws Exception {
        Runnable r = () -> System.out.println("runnable ran");
        r.run();
        Function<String, Integer> parse = Integer::parseInt;
        Supplier<String> bound = "abc"::toUpperCase;
        Function<String, String> unbound = String::trim;
        Supplier<ArrayList<String>> ctor = ArrayList::new;
        Function<Integer, ArrayList<String>> ctorCap = ArrayList::new;
        IntFunction<int[]> arrCtor = int[]::new;
        Function<Integer, String[][]> arr2Ctor = String[][]::new;
        BiFunction<String, String, Boolean> eq = String::equals;
        BiFunction<String, Integer, Character> charAt = String::charAt;
        Function<Integer, Box<Integer>> boxCtor = Box::new;
        p("method refs", parse.apply("42") + " " + bound.get() + " [" + unbound.apply("  t  ") + "] " + ctor.get().size() + " "
                + ctorCap.apply(5).size() + " " + arrCtor.apply(3).length + " " + arr2Ctor.apply(2).length + " "
                + eq.apply("a", "a") + " " + charAt.apply("hey", 1) + " " + boxCtor.apply(7));
        Derived d = new Derived();
        p("super:: and this::", d.viaSuper().get() + " " + d.viaThis().get());
        Base asBase = d;
        Supplier<String> virt = asBase::hello;
        p("bound virtual", virt.get());
        StringBuilder target = new StringBuilder("x");
        Supplier<String> boundSnapshot = target::toString;
        target.append("y");
        p("bound receiver evaluated once", boundSnapshot.get());
        String[] holder = {"first"};
        Supplier<Integer> boundLen = holder[0]::length;
        holder[0] = "second-longer";
        p("bound receiver captured at creation", boundLen.get());
        try {
            String nul = null;
            Supplier<Integer> s = nul::length;
            p("bound null receiver", "no NPE at creation?! " + s);
        } catch (NullPointerException e) {
            p("bound null receiver", "NPE at creation");
        }
        BiFunction<String, String[], String> varargsRef = Lambdas::join;
        Function<String, String> varargsAdapt = s -> join("-", s, s);
        TriFunction<String, String, String, String> varargs3 = (a, b, c) -> join("+", a, b, c);
        p("varargs refs", varargsRef.apply(",", new String[]{"a", "b"}) + " " + varargsAdapt.apply("q") + " " + varargs3.apply("x", "y", "z"));
        IntToLongFunction w = Lambdas::widen;
        ToLongFunction<Integer> unboxWiden = Lambdas::widen;
        Function<Integer, Long> boxWiden = Lambdas::widen;
        IntBinaryOperator plus = Integer::sum;
        DoubleUnaryOperator dneg = x -> -x;
        LongSupplier ls = () -> Long.MAX_VALUE;
        p("adaptations", w.applyAsLong(5) + " " + unboxWiden.applyAsLong(6) + " " + boxWiden.apply(7) + " " + plus.applyAsInt(3, 4) + " " + dneg.applyAsDouble(0.0) + " " + ls.getAsLong());
        ObjIntConsumer<StringBuilder> oic = StringBuilder::append;
        StringBuilder sbx = new StringBuilder();
        oic.accept(sbx, 65);
        BiConsumer<StringBuilder, Character> bc = StringBuilder::append;
        bc.accept(sbx, 'B');
        p("overloaded method ref", sbx);
        Lambdas self = new Lambdas();
        p("capture this", self.captureThis().get());
        self.field = 11;
        sfield = 21;
        p("capture this live", self.captureThis().get());
        Function<Integer, Integer> mixed = self.captureMixed(1L << 33, 0.5, 'A', true, (byte) -3, (short) 300, 1.5f);
        p("capture mixed", mixed.apply(1) + " " + mixed.apply(1));
        int local = 5;
        long llocal = -7L;
        double dlocal = 2.25;
        IntSupplier cap = () -> local * 2;
        DoubleSupplier capd = () -> llocal * dlocal;
        p("capture locals", cap.getAsInt() + " " + capd.getAsDouble());
        List<Supplier<Integer>> loop = new ArrayList<>();
        for (int i = 0; i < 3; i++) { int j = i; loop.add(() -> j * j); }
        for (String s : List.of("a", "bb")) loop.add(s::length);
        StringBuilder lsb = new StringBuilder();
        for (Supplier<Integer> s : loop) lsb.append(s.get()).append(' ');
        p("capture in loop", lsb);
        p("recursion via field", fact.applyAsInt(10));
        Function<Integer, Integer> inc = x -> x + 1, dbl = x -> x * 2;
        p("andThen/compose", inc.andThen(dbl).apply(3) + " " + inc.compose(dbl).apply(3) + " " + Function.<Integer>identity().apply(9));
        Predicate<String> empty = String::isEmpty;
        p("predicate", empty.negate().test("") + " " + empty.or(s -> s.startsWith("a")).test("abc") + " " + empty.and(s -> false).test("") + " " + Predicate.not(empty).test("x") + " " + Predicate.isEqual("q").test("q"));
        BinaryOperator<Integer> mx = BinaryOperator.maxBy(Comparator.naturalOrder());
        p("binaryop", mx.apply(3, 9) + " " + BinaryOperator.<String>minBy(Comparator.comparing(String::length)).apply("aaa", "b"));
        Shouter sh = s -> s.toUpperCase() + "!";
        p("default on lambda", sh.twice().shout("hi"));
        Comparator<String> byLen = Comparator.comparingInt(String::length);
        List<String> words = new ArrayList<>(List.of("ccc", "a", "bb", "aa", "c"));
        words.sort(byLen.thenComparing(Comparator.reverseOrder()));
        p("comparator chain", words);
        words.sort(Comparator.comparing((String s) -> s.charAt(0)).reversed().thenComparing(String::length));
        p("comparator reversed", words);
        words.sort(Comparator.nullsFirst(Comparator.<String>naturalOrder()));
        p("nullsFirst", words);
        Thrower thrower = () -> { throw new java.io.IOException("from lambda"); };
        try { thrower.run(); } catch (java.io.IOException e) { p("checked through lambda", e.getMessage()); }
        Runnable bad = () -> { Object o = "s"; Integer i = (Integer) o; };
        try { bad.run(); } catch (ClassCastException e) { p("CCE in lambda", e.getMessage()); }
        @SuppressWarnings({"rawtypes", "unchecked"})
        Comparator raw = (Comparator<String>) String::compareTo;
        try { raw.compare(1, 2); } catch (ClassCastException e) { p("raw comparator CCE", e.getMessage()); }
        Counter c = new Counter();
        Runnable incr = c::inc;
        for (int i = 0; i < 5; i++) incr.run();
        p("bound mutation", c.n);
        Supplier<Supplier<String>> nested = () -> () -> "nested " + local;
        p("nested lambda", nested.get().get());
        Callable3 cc = Lambdas::sum3;
        p("custom FI", cc.call(1, 2, 3));
        Object asObj = (Runnable & java.io.Serializable) () -> { };
        p("intersection cast", (asObj instanceof Runnable) + " " + (asObj instanceof java.io.Serializable));
        Optional<String> opt = Optional.of("v");
        p("optional", opt.map(String::toUpperCase).orElse("none") + " " + Optional.empty().map(Object::toString).orElseGet(() -> "empty") + " " + opt.filter(s -> s.length() > 3).isPresent());
        Map<String, Integer> counts = new TreeMap<>();
        for (String s : "a b a c b a".split(" ")) counts.merge(s, 1, Integer::sum);
        counts.computeIfAbsent("z", k -> 26);
        counts.computeIfPresent("a", (k, v) -> v * 100);
        counts.replaceAll((k, v) -> v + k.length());
        StringBuilder fe = new StringBuilder();
        counts.forEach((k, v) -> fe.append(k).append(v));
        p("map lambdas", counts + " " + fe);
        List<Integer> nums = new ArrayList<>(List.of(5, 3, 8, 1));
        nums.removeIf(n -> n % 2 == 1);
        nums.replaceAll(n -> n * 10);
        p("list lambdas", nums);
        p("lambda toString class", (r.getClass().getInterfaces().length) + " " + (r.getClass().getInterfaces()[0] == Runnable.class));
        UnaryOperator<String> uo = String::strip;
        p("UnaryOperator", uo.apply("  u  ") + "|" + UnaryOperator.identity().apply("id"));
        Supplier<int[]> arrSup = () -> new int[]{1, 2};
        p("array supplier", arrSup.get().length);
        ToIntBiFunction<String, String> cmp = String::compareToIgnoreCase;
        p("ToIntBiFunction", cmp.applyAsInt("ABC", "abd"));
        Function<Object, String> objToString = Object::toString;
        p("Object::toString on boxed", objToString.apply(12) + " " + objToString.apply(List.of(1)));
    }
    interface Callable3 { int call(int a, int b, int c); }
}
