package feature;

/** Nested `if` / `else if` / `else` and mixed compares. */
final class BranchSuite {
    static void run() {
        System.out.println("branch:sign " + sign(-3) + sign(0) + sign(9));
        System.out.println("branch:nest " + nest(2, 5));
        System.out.println("branch:str " + pick("on", true));
        System.out.println("branch:mix " + mix('q', 11L));
    }

    static int sign(int x) {
        if (x < 0) {
            return -1;
        } else if (x > 0) {
            return 1;
        } else {
            return 0;
        }
    }

    static int nest(int a, int b) {
        if (a < b) {
            if (a == 0) {
                return 10;
            } else if (b > 10) {
                return 20;
            } else {
                return 30;
            }
        } else if (a == b) {
            return 40;
        } else {
            return 50;
        }
    }

    static int pick(String mode, boolean on) {
        if ("on".equals(mode)) {
            if (on) {
                return 1;
            } else {
                return 2;
            }
        } else if ("off".equals(mode)) {
            return 3;
        } else {
            return 4;
        }
    }

    static long mix(char c, long n) {
        long out = n;
        if (c == 'a') {
            out += 1;
        } else if (c == 'b') {
            out += 2;
        } else if (c == 'q') {
            if (n % 2 == 0) {
                out += 4;
            } else {
                out += 5;
            }
        } else {
            out += 9;
        }
        return out;
    }
}