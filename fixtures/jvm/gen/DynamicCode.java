import java.nio.file.Files;
import java.nio.file.Path;
import java.util.function.Consumer;
import jdk.internal.org.objectweb.asm.ClassWriter;
import jdk.internal.org.objectweb.asm.Handle;
import jdk.internal.org.objectweb.asm.MethodVisitor;
import jdk.internal.org.objectweb.asm.Opcodes;
import jdk.internal.org.objectweb.asm.Type;

/** Writes the class Dynamic: calls through the bootstrap methods of Bootstraps, as compilers of other languages emit. */
public class DynamicCode implements Opcodes {
    static final String OWNER = "Bootstraps";
    static final String START =
        "(Ljava/lang/invoke/MethodHandles$Lookup;Ljava/lang/String;Ljava/lang/invoke/MethodType;";
    static ClassWriter cw;

    static Handle bootstrap(String name, String more, String returns) {
        return new Handle(H_INVOKESTATIC, OWNER, name, START + more + ")" + returns, false);
    }

    static Handle bootstrap(String name) { return bootstrap(name, "", "Ljava/lang/invoke/CallSite;"); }

    static void method(int access, String name, String descriptor, Consumer<MethodVisitor> body) {
        MethodVisitor m = cw.visitMethod(access, name, descriptor, null, null);
        m.visitCode();
        body.accept(m);
        m.visitMaxs(0, 0);
        m.visitEnd();
    }

    static void print(MethodVisitor m, String type) {
        m.visitMethodInsn(INVOKESTATIC, "java/lang/String", "valueOf", "(" + type + ")Ljava/lang/String;", false);
        m.visitMethodInsn(INVOKESTATIC, OWNER, "print", "(Ljava/lang/Object;)V", false);
    }

    /** A supplier of what a dynamic call answers, for Bootstraps.failure. */
    static void failure(MethodVisitor main, String name, Handle bootstrap, Object... constants) {
        method(ACC_STATIC, "call_" + name, "()Ljava/lang/Object;", m -> {
            m.visitInvokeDynamicInsn(name, "()Ljava/lang/Object;", bootstrap, constants);
            m.visitInsn(ARETURN);
        });
        main.visitLdcInsn(name);
        main.visitInvokeDynamicInsn("get", "()Ljava/util/function/Supplier;",
            new Handle(H_INVOKESTATIC, "java/lang/invoke/LambdaMetafactory", "metafactory", START
                + "Ljava/lang/invoke/MethodType;Ljava/lang/invoke/MethodHandle;Ljava/lang/invoke/MethodType;)Ljava/lang/invoke/CallSite;", false),
            Type.getType("()Ljava/lang/Object;"), new Handle(H_INVOKESTATIC, "Dynamic", "call_" + name, "()Ljava/lang/Object;", false),
            Type.getType("()Ljava/lang/Object;"));
        main.visitMethodInsn(INVOKESTATIC, OWNER, "failure", "(Ljava/lang/String;Ljava/util/function/Supplier;)V", false);
    }

    public static void main(String[] args) throws Exception {
        cw = new ClassWriter(ClassWriter.COMPUTE_FRAMES | ClassWriter.COMPUTE_MAXS);
        cw.visit(V21, ACC_PUBLIC | ACC_SUPER, "Dynamic", null, "java/lang/Object", null);
        method(ACC_PRIVATE | ACC_STATIC, "secret", "(I)I", m -> { m.visitVarInsn(ILOAD, 0); m.visitInsn(ICONST_3); m.visitInsn(IMUL); m.visitInsn(IRETURN); });
        // The call in a method that runs three times is one site.
        method(ACC_STATIC, "count", "()I", m -> { m.visitInvokeDynamicInsn("count", "()I", bootstrap("counter")); m.visitInsn(IRETURN); });
        method(ACC_PUBLIC | ACC_STATIC, "main", "([Ljava/lang/String;)V", m -> {
            m.visitInvokeDynamicInsn("all", "()Ljava/lang/Object;",
                bootstrap("constant", "IJFDLjava/lang/String;Ljava/lang/Class;Ljava/lang/invoke/MethodType;", "Ljava/lang/invoke/CallSite;"),
                7, 1L << 40, 1.5f, 2.25, "\u00e9\u0000\ud83d\ude00", Type.getType("[Ljava/util/List;"), Type.getType("(I[J)Ljava/lang/String;"));
            print(m, "Ljava/lang/Object;");
            m.visitInvokeDynamicInsn("all", "()Ljava/lang/String;",
                bootstrap("handles", "[Ljava/lang/invoke/MethodHandle;", "Ljava/lang/invoke/CallSite;"),
                new Handle(H_INVOKESTATIC, OWNER, "twice", "(Ljava/lang/String;)Ljava/lang/String;", false),
                new Handle(H_INVOKEVIRTUAL, OWNER, "plus", "(I)I", false),
                new Handle(H_NEWINVOKESPECIAL, OWNER, "<init>", "(I)V", false),
                new Handle(H_GETFIELD, OWNER, "field", "I", false),
                new Handle(H_INVOKEINTERFACE, "java/util/function/Supplier", "get", "()Ljava/lang/Object;", true),
                new Handle(H_INVOKESTATIC, "Dynamic", "secret", "(I)I", false),
                new Handle(H_INVOKEVIRTUAL, "java/lang/String", "length", "()I", false));
            print(m, "Ljava/lang/Object;");
            m.visitInsn(ICONST_1); m.visitLdcInsn(1L << 33); m.visitLdcInsn(0.5f); m.visitLdcInsn(0.25); m.visitLdcInsn("four"); m.visitInsn(ICONST_1);
            m.visitIntInsn(BIPUSH, 'a'); m.visitInsn(ICONST_M1); m.visitIntInsn(SIPUSH, -300);
            m.visitInvokeDynamicInsn("mix", "(IJFDLjava/lang/String;ZCBS)D", bootstrap("named"));
            print(m, "D");
            // Two calls with the same constants are two sites.
            for (int i = 0; i < 2; i++) { m.visitLdcInsn("void"); m.visitInvokeDynamicInsn("print", "(Ljava/lang/Object;)V", bootstrap("named")); }
            m.visitInvokeDynamicInsn("links", "()I", bootstrap("named"));
            print(m, "I");
            for (int i = 0; i < 5; i++) { m.visitMethodInsn(INVOKESTATIC, "Dynamic", "count", "()I", false); print(m, "I"); }
            failure(m, "checked", bootstrap("throwing"));
            failure(m, "unchecked", bootstrap("throwing"));
            failure(m, "error", bootstrap("throwing"));
            failure(m, "nothing", bootstrap("nothing"));
            failure(m, "otherType", bootstrap("otherType"));
            failure(m, "noSite", bootstrap("noSite", "[Ljava/lang/Object;", "Ljava/lang/Object;"), "a", 1);
            m.visitFieldInsn(GETSTATIC, OWNER, "links", "I");
            print(m, "I");
            m.visitInsn(RETURN);
        });
        cw.visitEnd();
        Files.write(Path.of(args[0], "Dynamic.class"), cw.toByteArray());
    }
}
