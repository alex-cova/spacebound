package feature;

/** Boolean logic: `&&` `||` `!` and non-short-circuit `&` `|` `^`. */
final class BooleanSuite {
    static void run() {
        boolean t = true;
        boolean f = false;
        System.out.println("bool:and " + (t && f));
        System.out.println("bool:or " + (t || f));
        System.out.println("bool:not " + (!t));
        System.out.println("bool:eq " + (t == f));
        System.out.println("bool:ne " + (t != f));
        System.out.println("bool:band " + (t & f));
        System.out.println("bool:bor " + (t | f));
        System.out.println("bool:bxor " + (t ^ f));
        System.out.println("bool:mix " + (t && f || (t ^ f)));
        System.out.println("bool:nest " + (!(f || false) && (t | f)));
        System.out.println("bool:sc " + shortCircuit());
        System.out.println("bool:nosc " + noShortCircuit());
        System.out.println("bool:cmp " + (3 < 5 && 5 <= 5 && 5 == 5 && 5 != 4));
    }

    static int shortCircuit() {
        int[] hit = {0};
        boolean v = false || side(hit, 1) || side(hit, 2);
        return (v ? 10 : 0) + hit[0];
    }

    static int noShortCircuit() {
        int[] hit = {0};
        boolean v = false | side(hit, 1) | side(hit, 2);
        return (v ? 10 : 0) + hit[0];
    }

    static boolean side(int[] hit, int tag) {
        hit[0] = hit[0] * 10 + tag;
        return tag == 2;
    }
}