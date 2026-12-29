// Call-cost microbenchmark. Usage: Calls <iterations>
// Each case runs a dependent chain acc = f(acc) so no call can be dropped, and
// prints ns per call. Inc and Xor both implement Base.run and Op.apply, so no
// site can be resolved to one target by whole-program analysis; the receiver
// arrays are filled from the command line so their contents are unknown.
public class Calls {
    interface Op {
        int apply(int x);
    }

    abstract static class Base {
        abstract int run(int x);
    }

    static final class Inc extends Base implements Op {
        int run(int x) { return x + 1; }
        public int apply(int x) { return x + 1; }
    }

    static final class Xor extends Base implements Op {
        int run(int x) { return (x ^ 0x5bd1e995) + 1; }
        public int apply(int x) { return (x ^ 0x5bd1e995) + 1; }
    }

    static int incLocal(int x) { return x + 1; }

    static void report(String name, long t0, long t1, long n, int acc) {
        System.out.println("case=" + name + " ns_per_call=" + String.format("%.3f", (t1 - t0) / (double) n) + " checksum=" + acc);
    }

    public static void main(String[] args) {
        long n = args.length > 0 ? Long.parseLong(args[0]) : 50_000_000L;
        boolean mixed = args.length <= 1 || !args[1].equals("mono");
        Base[] bases = new Base[2];
        Op[] ops = new Op[2];
        Inc inc = new Inc();
        Xor xor = new Xor();
        bases[0] = inc; ops[0] = inc;
        bases[1] = mixed ? xor : inc; ops[1] = mixed ? xor : inc;
        int acc;
        long t0, t1;

        acc = 0; t0 = System.nanoTime();
        for (long i = 0; i < n; i++) acc = Targets.inc(acc);
        t1 = System.nanoTime(); report("static_other_class", t0, t1, n, acc);

        acc = 0; t0 = System.nanoTime();
        for (long i = 0; i < n; i++) acc = incLocal(acc);
        t1 = System.nanoTime(); report("static_same_class", t0, t1, n, acc);

        acc = 0; Base b0 = bases[0]; t0 = System.nanoTime();
        for (long i = 0; i < n; i++) acc = b0.run(acc);
        t1 = System.nanoTime(); report("virtual_mono_site", t0, t1, n, acc);

        acc = 0; t0 = System.nanoTime();
        for (long i = 0; i < n; i++) acc = bases[(int) (i & 1)].run(acc);
        t1 = System.nanoTime(); report("virtual_bimorphic", t0, t1, n, acc);

        acc = 0; Op o0 = ops[0]; t0 = System.nanoTime();
        for (long i = 0; i < n; i++) acc = o0.apply(acc);
        t1 = System.nanoTime(); report("interface_mono_site", t0, t1, n, acc);

        acc = 0; t0 = System.nanoTime();
        for (long i = 0; i < n; i++) acc = ops[(int) (i & 1)].apply(acc);
        t1 = System.nanoTime(); report("interface_bimorphic", t0, t1, n, acc);

        acc = 0; t0 = System.nanoTime();
        for (long i = 0; i < n; i++) acc = acc + 1;
        t1 = System.nanoTime(); report("loop_only", t0, t1, n, acc);
    }
}

final class Targets {
    static int inc(int x) { return x + 1; }
}
