package feature;

/** `tableswitch`, `lookupswitch`, strings, enums, and switch expressions. */
final class SwitchSuite {
    enum Size {
        S, M, L
    }

    static void run() {
        System.out.println("sw:int-d " + dense(2));
        System.out.println("sw:int-s " + sparse(1000));
        System.out.println("sw:str " + onString("yes"));
        System.out.println("sw:enum " + onSize(Size.M));
        System.out.println("sw:expr " + expr(3));
        System.out.println("sw:char " + onChar('b'));
        System.out.println("sw:fall " + fall(2));
        System.out.println("sw:null-str " + onString(null));
    }

    static int dense(int x) {
        return switch (x) {
            case 1 -> 10;
            case 2 -> 20;
            case 3 -> 30;
            default -> -1;
        };
    }

    static int sparse(int x) {
        switch (x) {
            case 10:
                return 1;
            case 1000:
                return 2;
            case -5:
                return 3;
            default:
                return -1;
        }
    }

    static int onSize(Size z) {
        return switch (z) {
            case S -> 1;
            case M -> 2;
            case L -> 3;
        };
    }

    static String expr(int n) {
        return switch (n) {
            case 1, 2 -> "low";
            case 3 -> "mid";
            default -> "high";
        };
    }

    static int onChar(char c) {
        switch (c) {
            case 'a':
                return 1;
            case 'b':
                return 2;
            default:
                return 0;
        }
    }

    @SuppressWarnings("fallthrough")
    static int fall(int x) {
        int v = 0;
        switch (x) {
            case 1:
                v += 1;
            case 2:
                v += 10;
                break;
            case 3:
                v += 100;
                break;
            default:
                v += 1000;
        }
        return v;
    }

    static int onString(String s) {
        if (s == null) {
            return -9;
        }
        return switch (s) {
            case "yes" -> 1;
            case "no" -> 0;
            default -> -1;
        };
    }
}