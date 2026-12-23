public class Assertions {
    public static void main(String[] args) {
        System.out.println("desired=" + Assertions.class.desiredAssertionStatus());
        try {
            assert false : "boom";
            System.out.println("assert-passed");
        } catch (AssertionError e) {
            System.out.println("assert-failed=" + e.getMessage());
        }
    }
}
