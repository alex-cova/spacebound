import java.lang.constant.ClassDesc;
import java.lang.constant.ConstantDescs;
import java.lang.constant.MethodTypeDesc;

/** Method descriptors after a lambda, as a program that reads class files has them. */
public class ClassDescriptors {
    public static void main(String[] args) {
        // On the JVM, linking this initializes ConstantDescs, without which the next line fails on JDK 25.
        Runnable first = () -> System.out.println("linked");
        first.run();
        System.out.println(MethodTypeDesc.ofDescriptor("(I[JLjava/lang/String;)V").displayDescriptor());
        System.out.println(ConstantDescs.CD_int.displayName() + " " + ClassDesc.of("a.B").descriptorString());
    }
}
