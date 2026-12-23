public class ConcatNull {
    public static void main(String[] args) {
        String n = null;
        try {
            String r = "x".concat(n);
            System.out.println("concat=" + r);
        } catch (NullPointerException e) {
            System.out.println("concat-npe");
        }
        try {
            String r = "x" + n;
            System.out.println("indy=" + r);
        } catch (NullPointerException e) {
            System.out.println("indy-npe");
        }
        System.out.println("valueOf=" + String.valueOf(n));
    }
}
