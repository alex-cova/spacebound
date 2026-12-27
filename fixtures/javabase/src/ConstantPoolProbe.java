import jdk.internal.reflect.ConstantPool;

/** The constant-pool surface is explicitly unavailable in a native image. */
public class ConstantPoolProbe {
    public static void main(String[] args) {
        try {
            new ConstantPool().getSize();
            System.out.println("unexpected");
        } catch (UnsupportedOperationException e) {
            System.out.println("unsupported=" + e.getMessage());
        }
    }
}
