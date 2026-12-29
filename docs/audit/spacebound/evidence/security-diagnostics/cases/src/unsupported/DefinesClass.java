import java.lang.invoke.MethodHandles;

public class DefinesClass {
    public static void main(String[] args) throws Exception {
        System.out.println("start");
        byte[] bytes = new byte[] {(byte) 0xCA, (byte) 0xFE, (byte) 0xBA, (byte) 0xBE};
        try {
            MethodHandles.lookup().defineClass(bytes);
            System.out.println("defined");
        } catch (Throwable t) {
            System.out.println("caught " + t.getClass().getName() + ": " + t.getMessage());
        }
    }
}
