import java.nio.file.Files;
import java.nio.file.Path;
import java.util.function.Consumer;
import jdk.internal.org.objectweb.asm.ClassWriter;
import jdk.internal.org.objectweb.asm.Label;
import jdk.internal.org.objectweb.asm.MethodVisitor;
import jdk.internal.org.objectweb.asm.Opcodes;

/** Writes the class Old as compilers did before Java 5: no class literals, no frames, no StringBuilder. */
public class OldCode implements Opcodes {
    static ClassWriter cw;

    static void method(int access, String name, String descriptor, Consumer<MethodVisitor> body) {
        MethodVisitor m = cw.visitMethod(access, name, descriptor, null, null);
        m.visitCode();
        body.accept(m);
        m.visitMaxs(0, 0);
        m.visitEnd();
    }

    static void print(MethodVisitor m) {
        m.visitMethodInsn(INVOKESTATIC, "java/lang/String", "valueOf", "(Ljava/lang/Object;)Ljava/lang/String;", false);
        m.visitVarInsn(ASTORE, 1);
        m.visitFieldInsn(GETSTATIC, "java/lang/System", "out", "Ljava/io/PrintStream;");
        m.visitVarInsn(ALOAD, 1);
        m.visitMethodInsn(INVOKEVIRTUAL, "java/io/PrintStream", "println", "(Ljava/lang/String;)V", false);
    }

    static void write(Path directory, String name, int version) throws Exception {
        cw = new ClassWriter(ClassWriter.COMPUTE_MAXS);
        cw.visit(version, ACC_PUBLIC | ACC_SUPER, name, null, "java/lang/Object", new String[] {"java/lang/Runnable"});
        cw.visitField(ACC_STATIC, "class$java$util$ArrayList", "Ljava/lang/Class;", null, null).visitEnd();
        method(ACC_PUBLIC, "<init>", "()V", m -> { m.visitVarInsn(ALOAD, 0); m.visitMethodInsn(INVOKESPECIAL, "java/lang/Object", "<init>", "()V", false); m.visitInsn(RETURN); });
        // What a class literal compiled to.
        method(ACC_STATIC | ACC_SYNTHETIC, "class$", "(Ljava/lang/String;)Ljava/lang/Class;", m -> {
            Label from = new Label(), to = new Label(), caught = new Label();
            m.visitTryCatchBlock(from, to, caught, "java/lang/ClassNotFoundException");
            m.visitLabel(from);
            m.visitVarInsn(ALOAD, 0);
            m.visitMethodInsn(INVOKESTATIC, "java/lang/Class", "forName", "(Ljava/lang/String;)Ljava/lang/Class;", false);
            m.visitLabel(to);
            m.visitInsn(ARETURN);
            m.visitLabel(caught);
            m.visitVarInsn(ASTORE, 1);
            m.visitTypeInsn(NEW, "java/lang/NoClassDefFoundError");
            m.visitInsn(DUP);
            m.visitVarInsn(ALOAD, 1);
            m.visitMethodInsn(INVOKEVIRTUAL, "java/lang/Throwable", "getMessage", "()Ljava/lang/String;", false);
            m.visitMethodInsn(INVOKESPECIAL, "java/lang/NoClassDefFoundError", "<init>", "(Ljava/lang/String;)V", false);
            m.visitInsn(ATHROW);
        });
        method(ACC_PUBLIC, "run", "()V", m -> {
            Label known = new Label(), done = new Label();
            m.visitFieldInsn(GETSTATIC, name, "class$java$util$ArrayList", "Ljava/lang/Class;");
            m.visitJumpInsn(IFNONNULL, known);
            m.visitLdcInsn("java.util.ArrayList");
            m.visitMethodInsn(INVOKESTATIC, name, "class$", "(Ljava/lang/String;)Ljava/lang/Class;", false);
            m.visitInsn(DUP);
            m.visitFieldInsn(PUTSTATIC, name, "class$java$util$ArrayList", "Ljava/lang/Class;");
            m.visitJumpInsn(GOTO, done);
            m.visitLabel(known);
            m.visitFieldInsn(GETSTATIC, name, "class$java$util$ArrayList", "Ljava/lang/Class;");
            m.visitLabel(done);
            print(m);
            m.visitInsn(RETURN);
        });
        method(ACC_PUBLIC | ACC_STATIC, "main", "([Ljava/lang/String;)V", m -> {
            m.visitTypeInsn(NEW, name);
            m.visitInsn(DUP);
            m.visitMethodInsn(INVOKESPECIAL, name, "<init>", "()V", false);
            m.visitInsn(DUP);
            m.visitMethodInsn(INVOKEINTERFACE, "java/lang/Runnable", "run", "()V", true);
            m.visitMethodInsn(INVOKEINTERFACE, "java/lang/Runnable", "run", "()V", true);
            m.visitTypeInsn(NEW, "java/lang/StringBuffer");
            m.visitInsn(DUP);
            m.visitMethodInsn(INVOKESPECIAL, "java/lang/StringBuffer", "<init>", "()V", false);
            m.visitLdcInsn("arguments ");
            m.visitMethodInsn(INVOKEVIRTUAL, "java/lang/StringBuffer", "append", "(Ljava/lang/String;)Ljava/lang/StringBuffer;", false);
            m.visitVarInsn(ALOAD, 0);
            m.visitInsn(ARRAYLENGTH);
            m.visitMethodInsn(INVOKEVIRTUAL, "java/lang/StringBuffer", "append", "(I)Ljava/lang/StringBuffer;", false);
            print(m);
            m.visitInsn(RETURN);
        });
        cw.visitEnd();
        Files.write(directory.resolve(name + ".class"), cw.toByteArray());
    }

    public static void main(String[] args) throws Exception {
        write(Path.of(args[0]), "Old1", V1_1);
        write(Path.of(args[0]), "Old4", V1_4);
    }
}
