public class PendingFlag {
    public static void main(String[] args) {
        try {
            boom();
            System.out.println("after-boom-no-catch");
        } catch (RuntimeException e) {
            System.out.println("caught=" + e.getMessage());
        }
        System.out.println("after=" + helper());
    }
    static void boom() { throw new RuntimeException("p1"); }
    static int helper() {
        try {
            throw new RuntimeException("p2");
        } catch (RuntimeException e) {
            return 7;
        }
    }
}
