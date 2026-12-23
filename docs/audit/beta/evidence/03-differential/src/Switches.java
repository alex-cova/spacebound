public class Switches {
    public static void main(String[] args) {
        System.out.println("t=" + table(2));
        System.out.println("l=" + lookup(42));
        System.out.println("lmiss=" + lookup(7));
        System.out.println("s=" + str("b"));
        System.out.println("smiss=" + str("z"));
    }

    static int table(int x) {
        switch (x) {
            case 0: return 10;
            case 1: return 11;
            case 2: return 12;
            default: return -1;
        }
    }

    static int lookup(int x) {
        switch (x) {
            case 10: return 1;
            case 42: return 2;
            case 1000: return 3;
            default: return 0;
        }
    }

    static String str(String s) {
        switch (s) {
            case "a": return "A";
            case "b": return "B";
            default: return "?";
        }
    }
}
