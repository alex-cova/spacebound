public class AltMeta {
    public static void main(String[] args) {
        Runnable r = (Runnable & java.io.Serializable) () -> System.out.println("alt");
        r.run();
    }
}
