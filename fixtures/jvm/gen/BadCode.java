import java.nio.file.Files;
import java.nio.file.Path;
import java.util.function.Consumer;
import jdk.internal.org.objectweb.asm.ClassWriter;
import jdk.internal.org.objectweb.asm.Label;
import jdk.internal.org.objectweb.asm.MethodVisitor;
import jdk.internal.org.objectweb.asm.Opcodes;

/** Writes one class for each rule that the JVM's verifier has, and that the class breaks. The build must reject each. */
public class BadCode implements Opcodes {
    static Path directory;

    static void bad(String name, int stack, int locals, Consumer<MethodVisitor> body) throws Exception {
        ClassWriter cw = new ClassWriter(0);
        cw.visit(V17, ACC_PUBLIC | ACC_SUPER, name, null, "java/lang/Object", null);
        cw.visitField(ACC_STATIC | ACC_FINAL, "fixed", "I", null, null).visitEnd();
        cw.visitField(0, "text", "Ljava/lang/String;", null, null).visitEnd();
        MethodVisitor m = cw.visitMethod(ACC_PUBLIC | ACC_STATIC, "main", "([Ljava/lang/String;)V", null, null);
        m.visitCode();
        body.accept(m);
        m.visitMaxs(stack, locals);
        m.visitEnd();
        MethodVisitor n = cw.visitMethod(ACC_STATIC, "number", "()I", null, null);
        n.visitCode(); n.visitInsn(ICONST_1); n.visitInsn(IRETURN); n.visitMaxs(1, 0); n.visitEnd();
        cw.visitEnd();
        Files.createDirectories(directory.resolve(name));
        Files.write(directory.resolve(name).resolve(name + ".class"), cw.toByteArray());
    }

    static void ops(MethodVisitor m, int... opcodes) { for (int o : opcodes) m.visitInsn(o); }

    public static void main(String[] args) throws Exception {
        directory = Path.of(args[0]);
        bad("Underflow", 2, 1, m -> ops(m, ICONST_1, IADD, POP, RETURN));
        bad("Overflow", 1, 1, m -> ops(m, ICONST_1, ICONST_1, POP2, RETURN));
        bad("FallsOff", 1, 1, m -> ops(m, ICONST_1, POP));
        bad("IntAsObject", 1, 1, m -> { m.visitInsn(ICONST_1); m.visitMethodInsn(INVOKEVIRTUAL, "java/lang/Object", "hashCode", "()I", false); ops(m, POP, RETURN); });
        bad("ObjectAsInt", 2, 1, m -> { m.visitVarInsn(ALOAD, 0); ops(m, ICONST_1, IADD, POP, RETURN); });
        bad("LongAsInt", 3, 1, m -> ops(m, LCONST_1, ICONST_1, IADD, POP, RETURN));
        bad("SplitsLong", 2, 1, m -> ops(m, LCONST_1, POP, POP, RETURN));
        bad("SwapsLong", 4, 1, m -> ops(m, LCONST_1, LCONST_1, SWAP, POP2, POP2, RETURN));
        bad("UnsetLocal", 1, 3, m -> { m.visitVarInsn(ILOAD, 2); ops(m, POP, RETURN); });
        bad("HalfLong", 2, 4, m -> { m.visitInsn(LCONST_1); m.visitVarInsn(LSTORE, 1); m.visitInsn(ICONST_1); m.visitVarInsn(ISTORE, 2); m.visitVarInsn(LLOAD, 1); ops(m, POP2, RETURN); });
        bad("LocalTooFar", 1, 1, m -> { m.visitInsn(ICONST_1); m.visitVarInsn(ISTORE, 5); m.visitInsn(RETURN); });
        bad("WrongReturn", 1, 1, m -> ops(m, ICONST_1, IRETURN));
        bad("WrongArgument", 1, 1, m -> { m.visitVarInsn(ALOAD, 0); m.visitMethodInsn(INVOKESTATIC, "java/lang/Integer", "parseInt", "(Ljava/lang/String;)I", false); ops(m, POP, RETURN); });
        bad("WrongField", 2, 1, m -> { m.visitInsn(FCONST_1); m.visitFieldInsn(PUTSTATIC, "WrongField", "fixed", "I"); m.visitInsn(RETURN); });
        bad("WrongReceiver", 1, 1, m -> { m.visitLdcInsn("s"); m.visitFieldInsn(GETFIELD, "WrongReceiver", "text", "Ljava/lang/String;"); ops(m, POP, RETURN); });
        bad("ThrowsString", 1, 1, m -> { m.visitLdcInsn("s"); m.visitInsn(ATHROW); });
        bad("Uninitialized", 1, 1, m -> { m.visitTypeInsn(NEW, "java/lang/Object"); m.visitMethodInsn(INVOKEVIRTUAL, "java/lang/Object", "hashCode", "()I", false); ops(m, POP, RETURN); });
        bad("InitTwice", 3, 1, m -> { m.visitTypeInsn(NEW, "java/lang/Object"); ops(m, DUP, DUP); m.visitMethodInsn(INVOKESPECIAL, "java/lang/Object", "<init>", "()V", false); m.visitMethodInsn(INVOKESPECIAL, "java/lang/Object", "<init>", "()V", false); ops(m, POP, RETURN); });
        bad("NeverInit", 1, 1, m -> { m.visitTypeInsn(NEW, "java/lang/Object"); m.visitFieldInsn(PUTSTATIC, "NeverInit", "any", "Ljava/lang/Object;"); m.visitInsn(RETURN); });
        bad("ArrayKind", 3, 1, m -> { m.visitInsn(ICONST_1); m.visitIntInsn(NEWARRAY, T_INT); ops(m, ICONST_0, FALOAD, POP, RETURN); });
        bad("ArrayStoreKind", 4, 1, m -> { m.visitVarInsn(ALOAD, 0); ops(m, ICONST_0, ICONST_1, IASTORE, RETURN); });
        bad("LengthOfString", 1, 1, m -> { m.visitLdcInsn("s"); ops(m, ARRAYLENGTH, POP, RETURN); });
        bad("UnevenJoin", 2, 1, m -> { Label l = new Label(); m.visitVarInsn(ALOAD, 0); m.visitJumpInsn(IFNULL, l); m.visitInsn(ICONST_1); m.visitLabel(l); m.visitInsn(RETURN); });
        bad("MixedJoin", 2, 1, m -> { Label a = new Label(), b = new Label(); m.visitVarInsn(ALOAD, 0); m.visitJumpInsn(IFNULL, a); m.visitInsn(ICONST_1); m.visitJumpInsn(GOTO, b); m.visitLabel(a); m.visitInsn(FCONST_1); m.visitLabel(b); ops(m, POP, RETURN); });
        bad("NoSuchMethod", 1, 1, m -> { m.visitMethodInsn(INVOKESTATIC, "NoSuchMethod", "missing", "()V", false); m.visitInsn(RETURN); });
        bad("NoSuchField", 1, 1, m -> { m.visitFieldInsn(GETSTATIC, "NoSuchField", "missing", "I"); ops(m, POP, RETURN); });
        bad("NotStatic", 1, 1, m -> { m.visitFieldInsn(GETSTATIC, "NotStatic", "text", "Ljava/lang/String;"); ops(m, POP, RETURN); });
    }
}
