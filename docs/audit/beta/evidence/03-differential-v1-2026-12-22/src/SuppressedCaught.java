public class SuppressedCaught {
    public static void main(String[] args) {
        RuntimeException primary = new RuntimeException("primary");
        RuntimeException extra = new RuntimeException("extra");
        primary.addSuppressed(extra);
        System.out.println("count=" + primary.getSuppressed().length);
        if (primary.getSuppressed().length > 0) {
            System.out.println("supp=" + primary.getSuppressed()[0].getMessage());
        }
        try {
            primary.addSuppressed(null);
            System.out.println("null-ok");
        } catch (NullPointerException e) {
            System.out.println("null-npe");
        }
        try {
            primary.addSuppressed(primary);
            System.out.println("self-ok");
        } catch (IllegalArgumentException e) {
            System.out.println("self-iae");
        }
        System.out.println("pmsg=" + primary.getMessage());
    }
}
