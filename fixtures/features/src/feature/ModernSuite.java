package feature;

/** Pattern matching `instanceof`, record patterns, sealed type switches. */
final class ModernSuite {
    sealed interface Expr permits Const, Plus {}

    record Const(int n) implements Expr {}

    record Plus(Expr left, Expr right) implements Expr {}

    static void run() {
        Object o = 42;
        if (o instanceof Integer i) {
            System.out.println("mod:inst " + i);
        }
        Expr tree = new Plus(new Const(2), new Const(3));
        System.out.println("mod:eval " + eval(tree));
        System.out.println("mod:sw " + classify("ok"));
    }

    static int eval(Expr e) {
        return switch (e) {
            case Const(int n) -> n;
            case Plus(var l, var r) -> eval(l) + eval(r);
        };
    }

    static String classify(Object o) {
        return switch (o) {
            case Integer i -> "i:" + i;
            case String s -> "s:" + s.length();
            case null -> "nil";
            default -> "other";
        };
    }
}