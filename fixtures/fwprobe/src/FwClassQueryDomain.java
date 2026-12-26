public class FwClassQueryDomain {
    public static void main(String[] a) {
        // A class of the JDK has a domain without a code source.
        System.out.println(String.class.getProtectionDomain() != null);
        System.out.println(String.class.getProtectionDomain().getCodeSource());
        System.out.println(FwClassQueryDomain.class.getProtectionDomain().getCodeSource() != null);
    }
}
