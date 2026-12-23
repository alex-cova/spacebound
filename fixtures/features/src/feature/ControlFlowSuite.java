package feature;

/** Branches, loops, labels, and ternary. */
final class ControlFlowSuite {
    static void run() {
        int n = 0;
        if (n < 0) {
            n = 1;
        } else if (n == 0) {
            n = 2;
        } else {
            n = 3;
        }
        System.out.println("flow:if " + n);

        int sum = 0;
        for (int i = 0; i < 4; i++) {
            if (i == 2) {
                continue;
            }
            sum += i;
        }
        System.out.println("flow:for " + sum);

        int k = 3;
        while (k > 0) {
            k--;
        }
        System.out.println("flow:while " + k);

        int m = 0;
        do {
            m++;
        } while (m < 2);
        System.out.println("flow:do " + m);

        outer:
        for (int i = 0; i < 3; i++) {
            for (int j = 0; j < 3; j++) {
                if (i == 1 && j == 1) {
                    break outer;
                }
            }
        }
        System.out.println("flow:label " + iAfterBreak());

        System.out.println("flow:tern " + (5 > 3 ? 9 : 0));
    }

    private static int iAfterBreak() {
        return 7;
    }
}