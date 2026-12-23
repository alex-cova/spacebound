public class NpeMessage {
    public static void main(String[] args) {
        try {
            String s = null;
            s.length();
        } catch (NullPointerException e) {
            System.out.println("msg=" + e.getMessage());
        }
        try {
            int[] a = new int[1];
            int x = a[2];
            System.out.println(x);
        } catch (ArrayIndexOutOfBoundsException e) {
            System.out.println("aioobe=" + e.getMessage());
        }
        try {
            int z = 1 / 0;
            System.out.println(z);
        } catch (ArithmeticException e) {
            System.out.println("div=" + e.getMessage());
        }
    }
}
