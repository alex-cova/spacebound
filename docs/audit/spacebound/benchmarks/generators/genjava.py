#!/usr/bin/env python3
"""Deterministic synthetic Java workload generator for the Spacebound audit.

Every workload prints a checksum, so a native build can be compared with the
JVM. The output is a source tree; `build_workload` in ../scripts/bench.py runs
javac and packages jars.

Usage:
  genjava.py <kind> <out-dir> [--n N] [--reachable F] [--seed S] [--edit E]

Kinds:
  hello        Hello World
  classes      N application classes (default 100) with fields, loops, a
               switch, string concatenation, an interface call, an override,
               and (every 10th class) ArrayList/HashMap use. Main reaches the
               first ceil(F*N) classes through group classes of 100.
  methods      N classes with 200 small methods each.
  cfg          N classes with 8 large branchy methods each.
  strings      N classes with 400 distinct string literals each.
  inherit      N hierarchies of depth 40 with overrides and super calls.
  iface        200 interfaces with default methods and N classes that
               implement 8 of them; dispatch through interface types.
  lambda       N classes with 20 lambdas / method references each.
  reflect      N classes created and called through Class.forName/invoke.
  deps         app of 20 classes + N dependency jars of 100 classes each
               (app uses 5 classes of each jar).
  biglib       app of 10 classes + one dependency jar of N classes of which
               the app reaches 5%.

Edits (applied to `classes`; class index k = N // 2 inside the reachable set):
  body         change one constant in C_k.compute (method body only)
  private      change C_k's private helper body
  classimpl    change every method body of C_k
  api          add a public method to C_k and call it from its group class
  constant     change C_k.K (a static final int that javac inlines into C_k+1)
  clinit       change C_k's static initializer
  superclass   add a method to the shared Base class
  interface    add a default method to the shared Op interface
"""
import argparse
import math
import os
import random

PKG_SPLIT = 1000  # classes per package
GROUP = 100       # classes per group class


def write(path, text):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "w") as f:
        f.write(text)


def pkg_of(i):
    return f"bench.p{i // PKG_SPLIT}"


def gen_hello(out, args):
    write(f"{out}/src/Hello.java", """public class Hello {
    public static void main(String[] args) {
        System.out.println("Hello, World!");
    }
}
""")
    return "Hello"


def class_source(i, n, edit, k):
    pkg = pkg_of(i)
    mult = 37 if (edit == "body" and i == k) else 31
    helper_xor = "a ^ 5" if (edit == "private" and i == k) else "a"
    kval = (i % 97) + (1 if (edit == "constant" and i == k) else 0)
    clinit = "created = 1;" if (edit == "clinit" and i == k) else "created = 0;"
    impl = edit == "classimpl" and i == k
    extra = ""
    if edit == "api" and i == k:
        extra = "    public int extra(int x) { return x * 3 + a; }\n"
    collections = ""
    if i % 10 == 0:
        collections = f"""
    public int collect(int n) {{
        java.util.ArrayList<Integer> list = new java.util.ArrayList<>();
        for (int j = 0; j < n; j++) list.add(j * a);
        java.util.HashMap<String, Integer> m = new java.util.HashMap<>();
        m.put(name, list.size());
        return m.get(name) + list.get(n - 1);
    }}
"""
    # C_{i+1} reads C_i.K, which javac inlines (a compile-time constant).
    prev_const = ""
    if i > 0:
        prev_const = f"    public static int prevK() {{ return {pkg_of(i - 1)}.C{i - 1}.K; }}\n"
    return f"""package {pkg};

import bench.Base;
import bench.Op;

public class C{i} extends Base implements Op {{
    public static final int K = {kval};
    static int created;
    static {{ {clinit} }}
    private int a;
    private long b;
    private String name;
    private Op next;

    public C{i}(int a) {{ super(a); this.a = a; this.b = a * 3L; this.name = "C{i}"; created++; }}

    @Override
    public int apply(int x) {{ return helper(x) + K; }}

    private int helper(int x) {{
        int s = 0;
        for (int j = 0; j < (x & 7) + 1; j++) {{
            s += (j * {mult}) ^ {helper_xor};
            if ((s & 1) == 0) s += 3; else s -= 1;
        }}
        return s;
    }}

    public int compute(int x) {{
        switch (x & 3) {{
            case 0: return x + a{" + 1" if impl else ""};
            case 1: return x * {mult} - (int) b;
            case 2: return x ^ 0x55;
            default: return -x;
        }}
    }}

    public String describe() {{ return name + ":" + a + "/" + b{' + "!"' if impl else ""}; }}

    public void link(Op op) {{ this.next = op; }}

    public int chain(int x) {{ return next == null ? x : next.apply(x) + 1; }}

    @Override
    public String toString() {{ return describe(); }}
{prev_const}{collections}{extra}}}
"""


def gen_classes(out, args):
    n = args.n
    reach = max(1, math.ceil(args.reachable * n))
    k = min(n // 2, reach - 1)
    edit = args.edit
    base_extra = ""
    if edit == "superclass":
        base_extra = "    public int baseExtra(int x) { return x - seed; }\n"
    write(f"{out}/src/bench/Base.java", f"""package bench;

public abstract class Base {{
    protected int seed;
    protected Base(int s) {{ seed = s; }}
    public int base(int x) {{ return x + seed; }}
{base_extra}}}
""")
    op_extra = ""
    if edit == "interface":
        op_extra = "    default int thrice(int x) { return apply(apply(apply(x))); }\n"
    write(f"{out}/src/bench/Op.java", f"""package bench;

public interface Op {{
    int apply(int x);
    default int twice(int x) {{ return apply(apply(x)); }}
{op_extra}}}
""")
    for i in range(n):
        write(f"{out}/src/{pkg_of(i).replace('.', '/')}/C{i}.java", class_source(i, n, edit, k))
    groups = math.ceil(reach / GROUP)
    for g in range(groups):
        lines = []
        prev = None
        for i in range(g * GROUP, min(reach, (g + 1) * GROUP)):
            v = f"c{i}"
            lines.append(f"        {pkg_of(i)}.C{i} {v} = new {pkg_of(i)}.C{i}(seed + {i % 13});")
            lines.append(f"        sum += {v}.apply(seed) + {v}.compute(seed) + {v}.describe().length() + {v}.base(1);")
            if i % 10 == 0:
                lines.append(f"        sum += {v}.collect(3);")
            if i > 0:
                lines.append(f"        sum += {pkg_of(i)}.C{i}.prevK();")
            if edit == "api" and i == k:
                lines.append(f"        sum += {v}.extra(seed);")
            if prev is not None:
                lines.append(f"        {v}.link({prev});")
                lines.append(f"        sum += {v}.chain(seed) + {v}.twice(1);")
            prev = v
        body = "\n".join(lines)
        write(f"{out}/src/bench/g/G{g}.java", f"""package bench.g;

public class G{g} {{
    public static long run(int seed) {{
        long sum = 0;
{body}
        return sum;
    }}
}}
""")
    calls = "\n".join(f"        sum += bench.g.G{g}.run({g % 7});" for g in range(groups))
    write(f"{out}/src/bench/Main.java", f"""package bench;

public class Main {{
    public static void main(String[] args) {{
        long sum = 0;
{calls}
        System.out.println("checksum=" + sum);
    }}
}}
""")
    return "bench.Main"


def gen_methods(out, args):
    n = args.n
    for i in range(n):
        ms = "\n".join(
            f"    int m{j}(int x) {{ return (x * {j + 1}) ^ ({i} + {j}); }}" for j in range(200))
        calls = "\n".join(f"        s += m{j}(x);" for j in range(200))
        write(f"{out}/src/bench/m/M{i}.java", f"""package bench.m;

public class M{i} {{
{ms}
    public int all(int x) {{
        int s = 0;
{calls}
        return s;
    }}
}}
""")
    calls = "\n".join(f"        sum += new bench.m.M{i}().all({i});" for i in range(n))
    write(f"{out}/src/bench/Main.java", f"""package bench;

public class Main {{
    public static void main(String[] args) {{
        long sum = 0;
{calls}
        System.out.println("checksum=" + sum);
    }}
}}
""")
    return "bench.Main"


def cfg_method(rng, name, depth_budget):
    lines = [f"    static int {name}(int x, int y) {{", "        int acc = x;"]

    def block(depth, indent):
        out = []
        for _ in range(rng.randint(3, 6)):
            r = rng.random()
            pad = " " * indent
            if depth > 0 and r < 0.3:
                c = rng.randint(1, 99)
                out.append(f"{pad}if ((acc ^ y) % {c} > {c // 2}) {{")
                out += block(depth - 1, indent + 4)
                out.append(f"{pad}}} else {{")
                out += block(depth - 1, indent + 4)
                out.append(f"{pad}}}")
            elif depth > 0 and r < 0.45:
                b = rng.randint(2, 9)
                out.append(f"{pad}for (int i{depth} = 0; i{depth} < (y & {b}); i{depth}++) {{")
                out += block(depth - 1, indent + 4)
                out.append(f"{pad}}}")
            elif depth > 0 and r < 0.55:
                out.append(f"{pad}switch (acc & 31) {{")
                for case in range(0, 32, rng.randint(1, 3)):
                    out.append(f"{pad}    case {case}: acc += {rng.randint(1, 1000)}; break;")
                out.append(f"{pad}    default: acc -= y;")
                out.append(f"{pad}}}")
            else:
                op = rng.choice(["+", "-", "^", "|", "&"])
                out.append(f"{pad}acc = (acc {op} {rng.randint(1, 1 << 20)}) * {rng.randint(1, 9)} + (y >>> {rng.randint(1, 7)});")
        return out

    lines += block(depth_budget, 8)
    lines += ["        return acc;", "    }"]
    return "\n".join(lines)


def gen_cfg(out, args):
    rng = random.Random(args.seed)
    n = args.n
    for i in range(n):
        methods = "\n".join(cfg_method(rng, f"f{j}", 4) for j in range(8))
        calls = " + ".join(f"f{j}(x, {j})" for j in range(8))
        write(f"{out}/src/bench/f/F{i}.java", f"""package bench.f;

public class F{i} {{
{methods}
    public static int all(int x) {{ return {calls}; }}
}}
""")
    calls = "\n".join(f"        sum += bench.f.F{i}.all({i});" for i in range(n))
    write(f"{out}/src/bench/Main.java", f"""package bench;

public class Main {{
    public static void main(String[] args) {{
        long sum = 0;
{calls}
        System.out.println("checksum=" + sum);
    }}
}}
""")
    return "bench.Main"


def gen_strings(out, args):
    n = args.n
    for i in range(n):
        lits = ",\n".join(f'        "s{i}_{j}_{(i * 7919 + j * 104729) % 1000003:x}"' for j in range(400))
        write(f"{out}/src/bench/s/S{i}.java", f"""package bench.s;

public class S{i} {{
    static final String[] TEXT = {{
{lits}
    }};
    public static int hash() {{
        int h = 0;
        for (String s : TEXT) h = h * 31 + s.length() + s.charAt(s.length() - 1);
        return h;
    }}
}}
""")
    calls = "\n".join(f"        sum += bench.s.S{i}.hash();" for i in range(n))
    write(f"{out}/src/bench/Main.java", f"""package bench;

public class Main {{
    public static void main(String[] args) {{
        long sum = 0;
{calls}
        System.out.println("checksum=" + sum);
    }}
}}
""")
    return "bench.Main"


def gen_inherit(out, args):
    n = args.n
    depth = 40
    for h in range(n):
        for d in range(depth):
            parent = "" if d == 0 else f" extends H{h}L{d - 1}"
            sup_v = f"super.v(x) + {d}" if d > 0 else f"x + {h}"
            sup_n = f'super.n() + "{d % 10}"' if d > 0 else '"h"'
            write(f"{out}/src/bench/h/H{h}L{d}.java", f"""package bench.h;

public class H{h}L{d}{parent} {{
    public int v(int x) {{ return {sup_v}; }}
    public String n() {{ return {sup_n}; }}
    public int w(int x) {{ return x * {d + 1}; }}
}}
""")
    lines = []
    for h in range(n):
        lines.append(f"        {{ bench.h.H{h}L0 o = new bench.h.H{h}L{depth - 1}(); sum += o.v(1) + o.n().length() + o.w(2); }}")
        lines.append(f"        {{ bench.h.H{h}L0 o = new bench.h.H{h}L{depth // 2}(); sum += o.v(3) + o.w(4); }}")
    body = "\n".join(lines)
    write(f"{out}/src/bench/Main.java", f"""package bench;

public class Main {{
    public static void main(String[] args) {{
        long sum = 0;
{body}
        System.out.println("checksum=" + sum);
    }}
}}
""")
    return "bench.Main"


def gen_iface(out, args):
    n = args.n
    rng = random.Random(args.seed)
    ni = 200
    for k in range(ni):
        write(f"{out}/src/bench/i/I{k}.java", f"""package bench.i;

public interface I{k} {{
    int f{k}(int x);
    default int g{k}(int x) {{ return f{k}(x) + {k}; }}
}}
""")
    impls = {}
    for i in range(n):
        ks = sorted(rng.sample(range(ni), 8))
        impls[i] = ks
        methods = "\n".join(f"    public int f{k}(int x) {{ return x * {k + 1} + {i}; }}" for k in ks)
        ifs = ", ".join(f"bench.i.I{k}" for k in ks)
        write(f"{out}/src/bench/x/X{i}.java", f"""package bench.x;

public class X{i} implements {ifs} {{
{methods}
}}
""")
    groups = math.ceil(n / GROUP)
    for g in range(groups):
        lines = []
        for i in range(g * GROUP, min(n, (g + 1) * GROUP)):
            lines.append(f"        {{ bench.x.X{i} o = new bench.x.X{i}();")
            for k in impls[i]:
                lines.append(f"          bench.i.I{k} r{k} = o; sum += r{k}.f{k}(seed) + r{k}.g{k}(seed);")
            lines.append("        }")
        body = "\n".join(lines)
        write(f"{out}/src/bench/g/D{g}.java", f"""package bench.g;

public class D{g} {{
    public static long run(int seed) {{
        long sum = 0;
{body}
        return sum;
    }}
}}
""")
    calls = "\n".join(f"        sum += bench.g.D{g}.run({g % 5});" for g in range(groups))
    write(f"{out}/src/bench/Main.java", f"""package bench;

public class Main {{
    public static void main(String[] args) {{
        long sum = 0;
{calls}
        System.out.println("checksum=" + sum);
    }}
}}
""")
    return "bench.Main"


def gen_lambda(out, args):
    n = args.n
    for i in range(n):
        write(f"{out}/src/bench/l/L{i}.java", f"""package bench.l;

import java.util.ArrayList;
import java.util.List;
import java.util.function.*;

public class L{i} {{
    private int base = {i};
    static int stat(int x) {{ return x + {i}; }}
    int inst(int x) {{ return x * base; }}
    public long run(int seed) {{
        long sum = 0;
        IntUnaryOperator a = x -> x + {i};
        IntUnaryOperator b = x -> x * seed;
        IntUnaryOperator c = L{i}::stat;
        IntUnaryOperator d = this::inst;
        IntBinaryOperator e = (x, y) -> x * y + base;
        Function<String, Integer> f = String::length;
        Supplier<String> g = () -> "L{i}" + seed;
        Supplier<List<Integer>> h = ArrayList::new;
        Predicate<Integer> p = x -> (x & 1) == 0;
        BiFunction<Integer, Integer, Integer> q = Integer::sum;
        ToIntFunction<String> r = s -> s.hashCode() & 0xff;
        IntFunction<int[]> s = int[]::new;
        Runnable t = () -> base++;
        UnaryOperator<String> u = x -> x + "!";
        LongSupplier v = () -> base * 2L;
        DoubleUnaryOperator w = x -> x / 2.0;
        IntPredicate z = x -> x > {i % 50};
        Consumer<List<Integer>> add = l -> l.add(base);
        BinaryOperator<Integer> max = BinaryOperator.maxBy(Integer::compare);
        Function<Integer, Integer> comp = ((Function<Integer, Integer>) x -> x + 1).andThen(x -> x * 2);
        List<Integer> list = h.get();
        add.accept(list);
        t.run();
        sum += a.applyAsInt(seed) + b.applyAsInt(2) + c.applyAsInt(3) + d.applyAsInt(4) + e.applyAsInt(5, 6);
        sum += f.apply(g.get()) + (p.test(seed) ? 1 : 0) + q.apply(7, 8) + r.applyAsInt("x{i}");
        sum += s.apply(3).length + u.apply("u").length() + v.getAsLong() + (long) w.applyAsDouble(9.0);
        sum += (z.test(seed) ? 1 : 0) + list.size() + max.apply(3, 4) + comp.apply(5);
        return sum + ("" + sum + ":" + base).length();
    }}
}}
""")
    calls = "\n".join(f"        sum += new bench.l.L{i}().run({i % 11});" for i in range(n))
    write(f"{out}/src/bench/Main.java", f"""package bench;

public class Main {{
    public static void main(String[] args) {{
        long sum = 0;
{calls}
        System.out.println("checksum=" + sum);
    }}
}}
""")
    return "bench.Main"


def gen_reflect(out, args):
    n = args.n
    for i in range(n):
        write(f"{out}/src/bench/r/R{i}.java", f"""package bench.r;

public class R{i} {{
    public int field = {i};
    public R{i}() {{}}
    public int run(int x) {{ return x * {i % 17 + 1} + field; }}
    public String name() {{ return "R{i}"; }}
}}
""")
    write(f"{out}/src/bench/Main.java", f"""package bench;

import java.lang.reflect.Method;

public class Main {{
    public static void main(String[] args) throws Exception {{
        long sum = 0;
        for (int i = 0; i < {n}; i++) {{
            Class<?> c = Class.forName("bench.r.R" + i);
            Object o = c.getDeclaredConstructor().newInstance();
            Method run = c.getMethod("run", int.class);
            Method name = c.getMethod("name");
            sum += (Integer) run.invoke(o, i) + ((String) name.invoke(o)).length();
            sum += c.getField("field").getInt(o);
        }}
        System.out.println("checksum=" + sum);
    }}
}}
""")
    return "bench.Main"


def dep_class(d, i):
    return f"""package dep{d};

public class D{i} {{
    private int v;
    public D{i}(int v) {{ this.v = v; }}
    public int work(int x) {{
        int s = v;
        for (int j = 0; j < (x & 3) + 1; j++) s = s * 31 + j;
        return s;
    }}
    public String label() {{ return "dep{d}.D{i}:" + v; }}
}}
"""


def gen_deps(out, args, jars=None, per_jar=100, used=5, app_classes=20):
    jars = args.n if jars is None else jars
    for d in range(jars):
        for i in range(per_jar):
            write(f"{out}/dep{d}/src/dep{d}/D{i}.java", dep_class(d, i))
    for a in range(app_classes):
        lines = []
        for d in range(jars):
            for u in range(used):
                i = (a * 7 + u * 13) % per_jar
                lines.append(f"        sum += new dep{d}.D{i}(seed + {u}).work(seed) + new dep{d}.D{i}({a}).label().length();")
        body = "\n".join(lines)
        write(f"{out}/app/src/app/A{a}.java", f"""package app;

public class A{a} {{
    public static long run(int seed) {{
        long sum = 0;
{body}
        return sum;
    }}
}}
""")
    calls = "\n".join(f"        sum += app.A{a}.run({a});" for a in range(app_classes))
    write(f"{out}/app/src/app/Main.java", f"""package app;

public class Main {{
    public static void main(String[] args) {{
        long sum = 0;
{calls}
        System.out.println("checksum=" + sum);
    }}
}}
""")
    return "app.Main"


def gen_biglib(out, args):
    n = args.n
    for i in range(n):
        write(f"{out}/dep0/src/dep0/D{i}.java", dep_class(0, i))
    reached = max(1, n // 20)
    app_classes = 10
    per_app = math.ceil(reached / app_classes)
    for a in range(app_classes):
        lines = []
        for i in range(a * per_app, min(reached, (a + 1) * per_app)):
            idx = (i * 20) % n
            lines.append(f"        sum += new dep0.D{idx}(seed).work(seed) + new dep0.D{idx}({a}).label().length();")
        body = "\n".join(lines) or "        sum += seed;"
        write(f"{out}/app/src/app/A{a}.java", f"""package app;

public class A{a} {{
    public static long run(int seed) {{
        long sum = 0;
{body}
        return sum;
    }}
}}
""")
    calls = "\n".join(f"        sum += app.A{a}.run({a});" for a in range(app_classes))
    write(f"{out}/app/src/app/Main.java", f"""package app;

public class Main {{
    public static void main(String[] args) {{
        long sum = 0;
{calls}
        System.out.println("checksum=" + sum);
    }}
}}
""")
    return "app.Main"


GENERATORS = {
    "hello": gen_hello, "classes": gen_classes, "methods": gen_methods, "cfg": gen_cfg,
    "strings": gen_strings, "inherit": gen_inherit, "iface": gen_iface, "lambda": gen_lambda,
    "reflect": gen_reflect, "deps": gen_deps, "biglib": gen_biglib,
}


def main():
    p = argparse.ArgumentParser()
    p.add_argument("kind", choices=sorted(GENERATORS))
    p.add_argument("out")
    p.add_argument("--n", type=int, default=100)
    p.add_argument("--reachable", type=float, default=1.0)
    p.add_argument("--seed", type=int, default=1)
    p.add_argument("--edit", default=None)
    args = p.parse_args()
    main_class = GENERATORS[args.kind](args.out, args)
    write(f"{args.out}/MAIN", main_class + "\n")
    print(main_class)


if __name__ == "__main__":
    main()
