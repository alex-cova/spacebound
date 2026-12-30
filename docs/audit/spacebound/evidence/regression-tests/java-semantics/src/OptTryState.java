// Local and field state at exception handlers: values changed before the throwing
// instruction must be seen in catch and finally, values changed after must not,
// including in loops, nested handlers, switch, finally-rethrow, and objects that
// do not escape (stack allocation) crossing handlers.
public class OptTryState {
    static void p(String k, Object v) { System.out.println(k + " = " + v); }
    static volatile int zero = 0;
    static final class Acc { int v; String s = "-"; }
    static int[] arr = new int[2];

    static int stateAtThrow(int kind) {
        int a = 1, b = 10;
        long c = 100;
        double d = 1.5;
        try {
            a = 2;
            b += a;
            c *= b;
            d += 0.25;
            if (kind == 0) b = 1 / zero;
            a = 3;
            if (kind == 1) arr[5] = a;
            c = 7;
            if (kind == 2) ((Object) "x").getClass().cast(1);
            d = 9;
            if (kind == 3) { Object o = null; o.hashCode(); }
            a = 4;
        } catch (RuntimeException e) {
            return a * 1000000 + b * 1000 + (int) c + (int) (d * 100) * 7;
        }
        return -(a * 1000000 + b * 1000 + (int) c + (int) (d * 100) * 7);
    }

    static String loops() {
        int ok = 0, bad = 0, sum = 0, last = -1;
        for (int i = 0; i < 20; i++) {
            try {
                last = i;
                if (i % 3 == 0) throw new IllegalStateException("x" + i);
                sum += i;
                ok++;
            } catch (IllegalStateException e) {
                bad++;
                sum -= last;
                continue;
            } finally {
                sum++;
            }
        }
        return ok + " " + bad + " " + sum + " " + last;
    }

    static String nested() {
        StringBuilder sb = new StringBuilder();
        int x = 0;
        try {
            try {
                x = 1;
                try {
                    x = 2;
                    throw new ArithmeticException("inner");
                } finally {
                    sb.append("f1:").append(x).append(' ');
                    x = 3;
                }
            } catch (ArithmeticException e) {
                sb.append("c2:").append(x).append(' ');
                x = 4;
                throw new IllegalArgumentException(e.getMessage());
            } finally {
                sb.append("f2:").append(x).append(' ');
                x = 5;
            }
        } catch (IllegalArgumentException e) {
            sb.append("c3:").append(x).append(' ').append(e.getMessage());
        }
        return sb.toString();
    }

    static int acc(int n) {
        Acc a = new Acc();
        Acc b = new Acc();
        try {
            for (int i = 0; i < n; i++) {
                a.v += i;
                Acc t = new Acc();
                t.v = i;
                b.v += t.v * 2;
                if (i == 5) { b.s = "five"; throw new IllegalStateException(); }
                b.s = "not yet";
            }
        } catch (IllegalStateException e) {
            return a.v * 10000 + b.v * 10 + b.s.length();
        }
        return -a.v;
    }

    static int switchInTry(int k) {
        int r = 0;
        try {
            switch (k) {
                case 0: r = 1; r += 10 / zero; break;
                case 1: r = 2; arr[-1] = 0; break;
                case 2: r = 3; break;
                default: r = 4; throw new Error("default");
            }
            r += 100;
        } catch (ArithmeticException e) {
            r += 1000;
        } catch (ArrayIndexOutOfBoundsException e) {
            r += 2000;
        } catch (Throwable t) {
            r += 3000;
        }
        return r;
    }

    static int finallyReturnValue() {
        int v = 1;
        try {
            v = 2;
            return v;
        } finally {
            v = 3;
        }
    }

    static int[] order = new int[1];
    static int next() { return ++order[0]; }

    static String sideEffects() {
        order[0] = 0;
        int[] a = new int[4];
        String result = "";
        try {
            a[next()] = next() / (next() - 3);
        } catch (ArithmeticException e) {
            result += "AE calls=" + order[0];
        }
        order[0] = 0;
        try {
            a[next() * 10] = next();
        } catch (ArrayIndexOutOfBoundsException e) {
            result += " AIOOBE calls=" + order[0] + " " + e.getMessage();
        }
        order[0] = 0;
        Acc nul = null;
        try {
            nul.v = next() + next();
        } catch (NullPointerException e) {
            result += " NPE calls=" + order[0];
        }
        order[0] = 0;
        try {
            a[next()] += next() / zero;
        } catch (ArithmeticException e) {
            result += " compound calls=" + order[0] + " a1=" + a[1];
        }
        return result;
    }

    static int rethrowPrecise(boolean f) {
        int v = 0;
        try {
            try {
                v = 1;
                if (f) throw new UnsupportedOperationException();
                v = 2;
            } catch (RuntimeException e) {
                v += 10;
                throw e;
            }
        } catch (UnsupportedOperationException e) {
            v += 100;
        }
        return v;
    }

    public static void main(String[] args) {
        for (int round = 0; round < 3; round++) {
            for (int k = 0; k < 5; k++) p("state " + k, stateAtThrow(k));
            p("loops", loops());
            p("nested", nested());
            p("acc", acc(10) + " " + acc(3));
            for (int k = 0; k < 4; k++) p("switch " + k, switchInTry(k));
            p("finally return", finallyReturnValue());
            p("side effects", sideEffects());
            p("rethrow", rethrowPrecise(true) + " " + rethrowPrecise(false));
        }
    }
}
