// Object-model corners: bridge methods from covariant returns and generic
// interfaces (including default methods and interface bridges), super.default
// chains, megamorphic dispatch, assertions disabled by default, identity hash
// stable across collections, and equals/hashCode on records
// holding NaN and signed zero.
import java.util.*;

public class ObjectBridges {
    static void p(String k, Object v) { System.out.println(k + " = " + v); }

    interface Shape<T extends Number> { T area(); default String describe(T scale) { return "shape " + area() + " x" + scale; } }
    interface Square extends Shape<Integer> { @Override default String describe(Integer s) { return "square " + area() + " x" + s + " / " + Shape.super.describe(s); } }
    static class Sq implements Square { public Integer area() { return 4; } }
    interface Producer { Object make(); }
    interface StringProducer extends Producer { @Override String make(); }
    static class Impl implements StringProducer { public String make() { return "made"; } }
    static abstract class Base<T> { String accept(T t) { return "Base " + t; } }
    static class Derived extends Base<String> { @Override String accept(String t) { return "Derived " + t.length() + " " + super.accept(t); } }
    static class A { A self() { return this; } String who() { return "A"; } }
    static class B extends A { @Override B self() { return this; } @Override String who() { return "B"; } }
    static class C extends B { @Override C self() { return this; } @Override String who() { return "C"; } }
    interface I { default String d() { return "I"; } }
    interface J extends I { @Override default String d() { return "J>" + I.super.d(); } }
    interface K extends J { @Override default String d() { return "K>" + J.super.d(); } }
    static class Leaf implements K { @Override public String d() { return "Leaf>" + K.super.d(); } }

    interface Op { int apply(int x); }
    static final class O0 implements Op { public int apply(int x) { return x + 1; } }
    static final class O1 implements Op { public int apply(int x) { return x * 3; } }
    static final class O2 implements Op { public int apply(int x) { return x ^ 0x55; } }
    static final class O3 implements Op { public int apply(int x) { return x - 7; } }
    static final class O4 implements Op { public int apply(int x) { return x << 1; } }
    static final class O5 implements Op { public int apply(int x) { return x >>> 1; } }

    record D(double d, float f) { }
    static boolean sideEffect;
    static boolean touch() { sideEffect = true; return false; }

    @SuppressWarnings({"unchecked", "rawtypes"})
    public static void main(String[] args) {
        Shape s = new Sq();
        p("interface bridge", s.describe(3) + " " + s.area());
        try { s.describe(2.5); } catch (ClassCastException e) { p("bridge CCE", e.getMessage()); }
        Producer pr = new Impl();
        p("covariant interface", pr.make() + " " + ((StringProducer) pr).make().length());
        Base b = new Derived();
        p("generic override", b.accept("hi"));
        try { b.accept(5); } catch (ClassCastException e) { p("generic CCE", e.getMessage()); }
        A a = new C();
        p("covariant chain", a.self().who() + " " + a.self().getClass().getSimpleName() + " " + ((B) a).self().who());
        p("super default chain", new Leaf().d());
        Op[] ops = {new O0(), new O1(), new O2(), new O3(), new O4(), new O5(), x -> x * x, x -> -x};
        int acc = 1;
        for (int i = 0; i < 1_000_000; i++) acc = ops[(acc & 0x7fffffff) % ops.length].apply(acc + i);
        p("megamorphic", acc);
        assert touch() : "never";
        p("assert disabled", !sideEffect + " " + ObjectBridges.class.desiredAssertionStatus());
        Object[] objs = new Object[5000];
        int[] hashes = new int[objs.length];
        for (int i = 0; i < objs.length; i++) { objs[i] = i % 2 == 0 ? new Object() : new A(); hashes[i] = System.identityHashCode(objs[i]); }
        List<byte[]> junk = new ArrayList<>();
        for (int i = 0; i < 2000; i++) { junk.add(new byte[4096]); if (junk.size() > 100) junk.clear(); }
        System.gc();
        int changed = 0;
        for (int i = 0; i < objs.length; i++) if (hashes[i] != System.identityHashCode(objs[i]) || hashes[i] != objs[i].hashCode()) changed++;
        p("identity hash stable", changed);
        Set<Object> ids = Collections.newSetFromMap(new IdentityHashMap<>());
        Collections.addAll(ids, objs);
        p("identity map", ids.size() + " " + ids.contains(objs[77]) + " " + ids.contains(new Object()));
        p("record NaN", new D(Double.NaN, Float.NaN).equals(new D(Double.NaN, Float.NaN)) + " " + new D(0.0, 0f).equals(new D(-0.0, 0f)) + " " + (new D(Double.NaN, 1).hashCode() == new D(Double.NaN, 1).hashCode()) + " " + new D(-0.0, -0.0f));
        p("Arrays equals NaN", Arrays.equals(new double[]{Double.NaN}, new double[]{Double.NaN}) + " " + Arrays.equals(new double[]{0.0}, new double[]{-0.0}) + " " + Double.valueOf(0.0).equals(-0.0) + " " + Double.compare(0.0, -0.0) + " " + Float.compare(Float.NaN, Float.POSITIVE_INFINITY));
    }
}
