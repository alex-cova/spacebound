public class ThreadHooks {
    public static void main(String[] args) {
        Thread a = Thread.currentThread();
        Thread b = Thread.currentThread();
        System.out.println(a == b);
        System.out.println(a.getId() == b.getId());
        System.out.println(a.getContextClassLoader() == b.getContextClassLoader());
    }
}