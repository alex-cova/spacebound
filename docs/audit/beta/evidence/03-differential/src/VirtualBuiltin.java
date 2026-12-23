import java.io.File;

public class VirtualBuiltin {
    public static void main(String[] args) {
        Thread t = Thread.currentThread();
        System.out.println("threadClass=" + t.getClass().getName());
        System.out.println("threadStrNull=" + (t.toString() == null));
        System.out.println("threadStrHasThread=" + t.toString().contains("Thread"));
        File f = new File("/tmp/sb-audit-no-such-file");
        System.out.println("fileClass=" + f.getClass().getName());
        System.out.println("fileName=" + f.getName());
        System.out.println("fileExists=" + f.exists());
        try {
            Object o = t;
            System.out.println("virt=" + (o.toString().length() > 0));
        } catch (Throwable e) {
            System.out.println("virt-fail=" + e.getClass().getName() + ":" + e.getMessage());
        }
    }
}
