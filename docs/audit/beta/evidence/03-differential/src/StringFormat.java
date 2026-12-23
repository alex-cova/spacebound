public class StringFormat {
    public static void main(String[] args) {
        System.out.println("fmt=" + String.format("%s", "x"));
        System.out.println("fmt2=" + String.format("%s-%d", "a", 7));
        try {
            String fmt = null;
            System.out.println("fmtnull=" + String.format(fmt, "x"));
        } catch (NullPointerException e) {
            System.out.println("fmt-npe");
        }
    }
}
