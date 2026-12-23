public class SystemPropertyHooks {
    public static void main(String[] args) {
        System.setProperty("spacebound.test", "1");
        System.out.println(System.getProperty("spacebound.test"));
        System.out.println(System.getProperty("spacebound.missing"));
        System.out.println(System.getProperty("spacebound.missing", "def"));
        System.out.println(System.setProperty("spacebound.test", "2"));
        System.out.println(System.getProperty("spacebound.test"));
    }
}