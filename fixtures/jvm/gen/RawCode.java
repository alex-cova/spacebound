import java.nio.file.Files;
import java.nio.file.Path;
import java.util.function.Consumer;
import jdk.internal.org.objectweb.asm.ClassWriter;
import jdk.internal.org.objectweb.asm.Label;
import jdk.internal.org.objectweb.asm.MethodVisitor;
import jdk.internal.org.objectweb.asm.Opcodes;
import jdk.internal.org.objectweb.asm.Type;

/** Writes the class Raw: instructions and instruction orders that javac never emits. */
public class RawCode implements Opcodes {
    static ClassWriter cw;
    static MethodVisitor main;

    /** A static method without parameters, called and printed by main. */
    static void method(String name, String returns, Consumer<MethodVisitor> body) {
        MethodVisitor m = cw.visitMethod(ACC_STATIC, name, "()" + returns, null, null);
        m.visitCode();
        body.accept(m);
        m.visitMaxs(0, 0);
        m.visitEnd();
        Label from = new Label(), to = new Label(), caught = new Label(), next = new Label();
        main.visitTryCatchBlock(from, to, caught, "java/lang/Throwable");
        main.visitLdcInsn(name);
        main.visitMethodInsn(INVOKESTATIC, "Raw", "print", "(Ljava/lang/String;)V", false);
        main.visitLabel(from);
        main.visitMethodInsn(INVOKESTATIC, "Raw", name, "()" + returns, false);
        String shown = returns.startsWith("L") || returns.startsWith("[") ? "Ljava/lang/Object;" : returns;
        main.visitMethodInsn(INVOKESTATIC, "java/lang/String", "valueOf", "(" + (shown.matches("[BSZ]") ? "I" : shown) + ")Ljava/lang/String;", false);
        main.visitMethodInsn(INVOKESTATIC, "Raw", "print", "(Ljava/lang/String;)V", false);
        main.visitLabel(to);
        main.visitJumpInsn(GOTO, next);
        main.visitLabel(caught);
        main.visitMethodInsn(INVOKEVIRTUAL, "java/lang/Object", "toString", "()Ljava/lang/String;", false);
        main.visitMethodInsn(INVOKESTATIC, "Raw", "print", "(Ljava/lang/String;)V", false);
        main.visitLabel(next);
    }

    static void ints(MethodVisitor m, int... values) { for (int v : values) m.visitIntInsn(SIPUSH, v); }
    static void ops(MethodVisitor m, int... opcodes) { for (int o : opcodes) m.visitInsn(o); }

    /** Combines `n` ints on the stack so that their order shows. */
    static void fold(MethodVisitor m, int n) {
        for (int i = 1; i < n; i++) { m.visitIntInsn(BIPUSH, 31); ops(m, IMUL, IADD); }
        m.visitInsn(IRETURN);
    }

    public static void main(String[] args) throws Exception {
        cw = new ClassWriter(ClassWriter.COMPUTE_FRAMES | ClassWriter.COMPUTE_MAXS) {
            @Override protected String getCommonSuperClass(String a, String b) { return "java/lang/Object"; }
        };
        cw.visit(V21, ACC_PUBLIC | ACC_SUPER, "Raw", null, "java/lang/Object", null);
        for (String f : new String[] {"Z", "B", "S", "C"}) cw.visitField(ACC_STATIC, "s" + f, f, null, null).visitEnd();
        for (String f : new String[] {"Z", "B", "S", "C"}) cw.visitField(0, "i" + f, f, null, null).visitEnd();
        MethodVisitor init = cw.visitMethod(ACC_PUBLIC, "<init>", "()V", null, null);
        init.visitCode(); init.visitVarInsn(ALOAD, 0); init.visitMethodInsn(INVOKESPECIAL, "java/lang/Object", "<init>", "()V", false);
        init.visitInsn(RETURN); init.visitMaxs(0, 0); init.visitEnd();
        MethodVisitor print = cw.visitMethod(ACC_STATIC, "print", "(Ljava/lang/String;)V", null, null);
        print.visitCode(); print.visitFieldInsn(GETSTATIC, "java/lang/System", "out", "Ljava/io/PrintStream;"); print.visitVarInsn(ALOAD, 0);
        print.visitMethodInsn(INVOKEVIRTUAL, "java/io/PrintStream", "println", "(Ljava/lang/String;)V", false);
        print.visitInsn(RETURN); print.visitMaxs(0, 0); print.visitEnd();
        main = cw.visitMethod(ACC_PUBLIC | ACC_STATIC, "main", "([Ljava/lang/String;)V", null, null);
        main.visitCode();

        stack();
        narrow();
        wide();
        compare();
        joins();
        handlers();
        switches();
        constants();
        objects();

        main.visitInsn(RETURN);
        main.visitMaxs(0, 0);
        main.visitEnd();
        cw.visitEnd();
        Files.write(Path.of(args[0], "Raw.class"), cw.toByteArray());
    }

    /** Every form of the stack instructions that JVMS 6.5 lists. */
    static void stack() {
        method("swap", "I", m -> { ints(m, 1, 2); m.visitInsn(SWAP); fold(m, 2); });
        method("nop", "I", m -> { ops(m, NOP, ICONST_4, NOP, NOP, IRETURN); });
        method("pop2_ints", "I", m -> { ints(m, 1, 2, 3); ops(m, POP2, IRETURN); });
        method("pop2_long", "I", m -> { ints(m, 1); ops(m, LCONST_1, POP2, IRETURN); });
        method("pop2_double", "I", m -> { ints(m, 1); ops(m, DCONST_1, POP2, IRETURN); });
        method("dup_x1", "I", m -> { ints(m, 1, 2); m.visitInsn(DUP_X1); fold(m, 3); });
        method("dup_x2_1", "I", m -> { ints(m, 1, 2, 3); m.visitInsn(DUP_X2); fold(m, 4); });
        method("dup_x2_2", "J", m -> { m.visitLdcInsn(5L << 33); ints(m, 7); ops(m, DUP_X2, I2L, LADD, DUP2, POP2, L2I, IADD, I2L, LRETURN); });
        method("dup2_1", "I", m -> { ints(m, 1, 2); m.visitInsn(DUP2); fold(m, 4); });
        method("dup2_2", "J", m -> { m.visitLdcInsn(3L << 40); ops(m, DUP2, LADD, LRETURN); });
        method("dup2_x1_1", "I", m -> { ints(m, 1, 2, 3); m.visitInsn(DUP2_X1); fold(m, 5); });
        method("dup2_x1_2", "J", m -> { ints(m, 9); m.visitLdcInsn(1L << 35); ops(m, DUP2_X1, L2I, IADD, I2L, LADD, LRETURN); });
        method("dup2_x2_1", "I", m -> { ints(m, 1, 2, 3, 4); m.visitInsn(DUP2_X2); fold(m, 6); });
        method("dup2_x2_2", "J", m -> { ints(m, 3, 4); m.visitLdcInsn(1L << 36); ops(m, DUP2_X2, L2I, IADD, IADD, I2L, LADD, LRETURN); });
        method("dup2_x2_3", "J", m -> { m.visitLdcInsn(1L << 37); ints(m, 5, 6); ops(m, DUP2_X2, IMUL, I2L, LADD, DUP2, POP2, L2I, IADD, IADD, I2L, LRETURN); });
        method("dup2_x2_4", "D", m -> { m.visitLdcInsn(1.5); m.visitLdcInsn(1L << 38); ops(m, DUP2_X2, L2D, DADD, DUP2_X2, POP2, L2D, DSUB, DRETURN); });
        method("swap_types", "Ljava/lang/Object;", m -> { m.visitLdcInsn("a"); ops(m, FCONST_2, SWAP, DUP_X1, POP, POP, ARETURN); });
    }

    /** Values that do not fit a small type: the JVM cuts them at each of these places. */
    static void narrow() {
        String[] types = {"Z", "B", "S", "C"};
        int[] arrays = {T_BOOLEAN, T_BYTE, T_SHORT, T_CHAR};
        int[] store = {BASTORE, BASTORE, SASTORE, CASTORE}, load = {BALOAD, BALOAD, SALOAD, CALOAD};
        for (int i = 0; i < 4; i++) {
            String t = types[i];
            int at = i;
            for (int value : new int[] {2, 3, 0x12345, -1}) {
                String n = "_" + t + "_" + (value & 0xfffff);
                MethodVisitor r = cw.visitMethod(ACC_STATIC, "give" + n, "()" + t, null, null);
                r.visitCode(); r.visitLdcInsn(value); r.visitInsn(IRETURN); r.visitMaxs(0, 0); r.visitEnd();
                method("return" + n, "I", m -> { m.visitMethodInsn(INVOKESTATIC, "Raw", "give" + n, "()" + t, false); m.visitInsn(IRETURN); });
                method("static" + n, "I", m -> { m.visitLdcInsn(value); m.visitFieldInsn(PUTSTATIC, "Raw", "s" + t, t); m.visitFieldInsn(GETSTATIC, "Raw", "s" + t, t); m.visitInsn(IRETURN); });
                method("field" + n, "I", m -> {
                    m.visitTypeInsn(NEW, "Raw"); m.visitInsn(DUP); m.visitMethodInsn(INVOKESPECIAL, "Raw", "<init>", "()V", false);
                    m.visitInsn(DUP); m.visitLdcInsn(value); m.visitFieldInsn(PUTFIELD, "Raw", "i" + t, t); m.visitFieldInsn(GETFIELD, "Raw", "i" + t, t); m.visitInsn(IRETURN);
                });
                method("array" + n, "I", m -> {
                    m.visitInsn(ICONST_1); m.visitIntInsn(NEWARRAY, arrays[at]); ops(m, DUP, ICONST_0); m.visitLdcInsn(value);
                    ops(m, store[at], ICONST_0, load[at], IRETURN);
                });
            }
        }
    }

    static void wide() {
        method("wide_locals", "J", m -> {
            m.visitLdcInsn(1L << 34); m.visitVarInsn(LSTORE, 300); ints(m, 7); m.visitVarInsn(ISTORE, 65000); m.visitIincInsn(65000, -30000); m.visitIincInsn(65000, 32767);
            m.visitLdcInsn(2.5); m.visitVarInsn(DSTORE, 400); m.visitLdcInsn(1.5f); m.visitVarInsn(FSTORE, 256); m.visitLdcInsn("four"); m.visitVarInsn(ASTORE, 257);
            m.visitVarInsn(LLOAD, 300); m.visitVarInsn(ILOAD, 65000); ops(m, I2L, LADD); m.visitVarInsn(DLOAD, 400); m.visitVarInsn(FLOAD, 256); ops(m, F2D, DMUL, D2L, LADD);
            m.visitVarInsn(ALOAD, 257); m.visitMethodInsn(INVOKEVIRTUAL, "java/lang/String", "length", "()I", false); ops(m, I2L, LADD, LRETURN);
        });
        method("iinc_small", "I", m -> { ints(m, 1); m.visitVarInsn(ISTORE, 3); m.visitIincInsn(3, -128); m.visitIincInsn(3, 127); m.visitIincInsn(3, 128); m.visitVarInsn(ILOAD, 3); m.visitInsn(IRETURN); });
        method("goto_w", "I", m -> {
            Label far = new Label(), back = new Label(), end = new Label(); m.visitInsn(ICONST_0); m.visitVarInsn(ISTORE, 0); m.visitJumpInsn(200, far);
            m.visitLabel(back); m.visitIincInsn(0, 5); m.visitVarInsn(ILOAD, 0); ints(m, 12); m.visitJumpInsn(IF_ICMPGT, end);
            m.visitLabel(far); m.visitIincInsn(0, 1); m.visitJumpInsn(200, back); m.visitLabel(end); m.visitVarInsn(ILOAD, 0); m.visitInsn(IRETURN);
        });
        method("long_method", "I", m -> {
            Label end = new Label(), top = new Label(); m.visitInsn(ICONST_0); m.visitVarInsn(ISTORE, 0); m.visitLabel(top); m.visitVarInsn(ILOAD, 0); ints(m, 9000); m.visitJumpInsn(IF_ICMPGT, end);
            for (int i = 0; i < 8000; i++) { m.visitIincInsn(0, 1); m.visitInsn(NOP); m.visitInsn(NOP); }
            m.visitJumpInsn(GOTO, top); m.visitLabel(end); m.visitVarInsn(ILOAD, 0); m.visitInsn(IRETURN);
        });
    }

    static void compare() {
        Object[][] pairs = {{Float.NaN, 1f}, {1f, Float.NaN}, {0f, -0f}, {1f, 2f}, {2f, 1f}, {Float.NaN, Float.NaN}};
        for (int i = 0; i < pairs.length; i++) {
            Object a = pairs[i][0], b = pairs[i][1];
            method("fcmp" + i, "I", m -> { m.visitLdcInsn(a); m.visitLdcInsn(b); m.visitInsn(FCMPL); m.visitLdcInsn(a); m.visitLdcInsn(b); m.visitInsn(FCMPG); fold(m, 2); });
            Double c = ((Float) a).doubleValue(), d = ((Float) b).doubleValue();
            method("dcmp" + i, "I", m -> { m.visitLdcInsn(c); m.visitLdcInsn(d); m.visitInsn(DCMPL); m.visitLdcInsn(c); m.visitLdcInsn(d); m.visitInsn(DCMPG); fold(m, 2); });
        }
        for (int op : new int[] {IFEQ, IFNE, IFLT, IFGE, IFGT, IFLE})
            method("if" + op, "I", m -> { for (int v : new int[] {-1, 0, 1}) { Label yes = new Label(), end = new Label(); ints(m, v); m.visitJumpInsn(op, yes); m.visitInsn(ICONST_0); m.visitJumpInsn(GOTO, end); m.visitLabel(yes); m.visitInsn(ICONST_1); m.visitLabel(end); } fold(m, 3); });
        for (int op : new int[] {IF_ACMPEQ, IF_ACMPNE})
            method("acmp" + op, "I", m -> {
                Label yes = new Label(), yes2 = new Label(); m.visitLdcInsn("a"); m.visitLdcInsn("a"); m.visitJumpInsn(op, yes); ints(m, 1); m.visitInsn(IRETURN);
                m.visitLabel(yes); ops(m, ACONST_NULL, ACONST_NULL); m.visitJumpInsn(op, yes2); ints(m, 2); m.visitInsn(IRETURN); m.visitLabel(yes2); ints(m, 3); m.visitInsn(IRETURN);
            });
    }

    /** Branches with values on the stack, and joins of different types. */
    static void joins() {
        method("stack_loop", "I", m -> {
            Label top = new Label(), end = new Label(); ints(m, 100, 5); m.visitLabel(top); ops(m, DUP); m.visitJumpInsn(IFEQ, end);
            ops(m, DUP_X1, IADD, SWAP, ICONST_1, ISUB); m.visitInsn(SWAP); m.visitInsn(SWAP); m.visitJumpInsn(GOTO, top); m.visitLabel(end); fold(m, 2);
        });
        method("mixed_stack", "D", m -> {
            Label other = new Label(), join = new Label(); m.visitLdcInsn(1.25); m.visitLdcInsn(9L); m.visitLdcInsn("x"); ints(m, 3); m.visitJumpInsn(IFLT, other);
            m.visitInsn(ICONST_1); m.visitJumpInsn(GOTO, join); m.visitLabel(other); m.visitInsn(ICONST_2); m.visitLabel(join);
            ops(m, SWAP, POP, I2L, LADD, L2D, DADD, DRETURN);
        });
        method("join_types", "Ljava/lang/Object;", m -> {
            Label b = new Label(), join = new Label(); m.visitInsn(ICONST_0); m.visitJumpInsn(IFEQ, b); m.visitLdcInsn("s"); m.visitJumpInsn(GOTO, join);
            m.visitLabel(b); m.visitInsn(ICONST_2); m.visitIntInsn(NEWARRAY, T_INT); m.visitLabel(join); m.visitTypeInsn(INSTANCEOF, "[I"); m.visitMethodInsn(INVOKESTATIC, "java/lang/Integer", "valueOf", "(I)Ljava/lang/Integer;", false); m.visitInsn(ARETURN);
        });
        method("dead_local", "I", m -> {
            Label b = new Label(), join = new Label(); ints(m, 1); m.visitJumpInsn(IFNE, b); m.visitLdcInsn("s"); m.visitVarInsn(ASTORE, 1); m.visitJumpInsn(GOTO, join);
            m.visitLabel(b); m.visitLdcInsn(4.5); m.visitVarInsn(DSTORE, 0); m.visitLabel(join); m.visitInsn(ICONST_5); m.visitVarInsn(ISTORE, 1); m.visitVarInsn(ILOAD, 1); m.visitInsn(IRETURN);
        });
        method("null_join", "Ljava/lang/Object;", m -> {
            Label b = new Label(), join = new Label(); ints(m, 1); m.visitJumpInsn(IFNE, b); m.visitLdcInsn("s"); m.visitJumpInsn(GOTO, join); m.visitLabel(b); m.visitInsn(ACONST_NULL); m.visitLabel(join); m.visitInsn(ARETURN);
        });
        method("dead_code", "I", m -> { m.visitInsn(ICONST_3); m.visitInsn(IRETURN); m.visitInsn(ICONST_4); m.visitInsn(IRETURN); });
    }

    static void handlers() {
        method("handler_is_loop", "I", m -> {
            // The handler covers itself: each exception thrown in it comes back to it.
            Label from = new Label(), to = new Label(), handler = new Label(), end = new Label(); m.visitTryCatchBlock(from, to, handler, "java/lang/ArithmeticException");
            m.visitInsn(ICONST_0); m.visitVarInsn(ISTORE, 0); m.visitInsn(ACONST_NULL); m.visitVarInsn(ASTORE, 1); m.visitLabel(from); ops(m, ICONST_1, ICONST_0, IDIV, POP, ACONST_NULL);
            m.visitLabel(handler); m.visitVarInsn(ASTORE, 1); m.visitIincInsn(0, 1); m.visitVarInsn(ILOAD, 0); m.visitInsn(ICONST_4); m.visitJumpInsn(IF_ICMPGE, end); ops(m, ICONST_1, ICONST_0, IREM); m.visitInsn(POP); m.visitInsn(ACONST_NULL); m.visitJumpInsn(GOTO, handler);
            m.visitLabel(to); m.visitLabel(end); m.visitVarInsn(ILOAD, 0); m.visitInsn(IRETURN);
        });
        method("handler_order", "I", m -> {
            // Two handlers cover the same code: the first one in the table wins, also when it is wider.
            Label from = new Label(), to = new Label(), a = new Label(), b = new Label(); m.visitTryCatchBlock(from, to, a, "java/lang/RuntimeException"); m.visitTryCatchBlock(from, to, b, "java/lang/ArithmeticException");
            m.visitLabel(from); ops(m, ICONST_1, ICONST_0, IDIV, IRETURN); m.visitLabel(to); m.visitLabel(a); ints(m, 10); m.visitInsn(IRETURN); m.visitLabel(b); ints(m, 20); m.visitInsn(IRETURN);
        });
        method("handler_locals", "J", m -> {
            // The handler sees a variable as it was at the instruction that threw.
            Label from = new Label(), to = new Label(), h = new Label(); m.visitTryCatchBlock(from, to, h, null); m.visitLdcInsn(1L << 40); m.visitVarInsn(LSTORE, 0); m.visitInsn(ICONST_0); m.visitVarInsn(ISTORE, 2);
            m.visitLabel(from); m.visitLdcInsn(5L); m.visitVarInsn(LSTORE, 0); m.visitVarInsn(ILOAD, 2); ops(m, ICONST_1, SWAP, IDIV); m.visitInsn(POP); m.visitLdcInsn(6L); m.visitVarInsn(LSTORE, 0); m.visitLabel(to); m.visitVarInsn(LLOAD, 0); m.visitInsn(LRETURN);
            m.visitLabel(h); m.visitInsn(POP); m.visitVarInsn(LLOAD, 0); m.visitLdcInsn(100L); ops(m, LMUL, LRETURN);
        });
        method("handler_clears_stack", "I", m -> {
            Label from = new Label(), to = new Label(), h = new Label(); m.visitTryCatchBlock(from, to, h, "java/lang/NullPointerException"); m.visitLabel(from); ints(m, 1, 2, 3); ops(m, LCONST_1, ACONST_NULL, ARRAYLENGTH, IRETURN); m.visitLabel(to);
            m.visitLabel(h); m.visitMethodInsn(INVOKEVIRTUAL, "java/lang/Object", "hashCode", "()I", false); ops(m, POP); ints(m, 77); m.visitInsn(IRETURN);
        });
        method("throw_null", "I", m -> { ops(m, ACONST_NULL, ATHROW); });
        method("monitor_split", "I", m -> {
            // Entered twice on one object, left in two places.
            Label b = new Label(), end = new Label(); m.visitLdcInsn("lock"); ops(m, DUP, DUP, MONITORENTER, MONITORENTER); m.visitLdcInsn("lock"); m.visitInsn(MONITOREXIT); ints(m, 1); m.visitJumpInsn(IFEQ, b);
            m.visitLdcInsn("lock"); m.visitInsn(MONITOREXIT); m.visitJumpInsn(GOTO, end); m.visitLabel(b); m.visitLdcInsn("lock"); m.visitInsn(MONITOREXIT); m.visitLabel(end);
            m.visitLdcInsn("lock"); m.visitMethodInsn(INVOKESTATIC, "java/lang/Thread", "holdsLock", "(Ljava/lang/Object;)Z", false); m.visitInsn(IRETURN);
        });
        method("monitor_null", "I", m -> { ops(m, ACONST_NULL, MONITORENTER, ICONST_1, IRETURN); });
        method("monitor_not_owned", "I", m -> { m.visitLdcInsn("free"); ops(m, MONITOREXIT, ICONST_1, IRETURN); });
    }

    static void switches() {
        method("empty_lookup", "I", m -> { Label d = new Label(); ints(m, 5); m.visitLookupSwitchInsn(d, new int[0], new Label[0]); m.visitLabel(d); ints(m, 6); m.visitInsn(IRETURN); });
        method("one_table", "I", m -> { Label a = new Label(), d = new Label(); ints(m, 5); m.visitTableSwitchInsn(5, 5, d, a); m.visitLabel(d); ints(m, 6); m.visitInsn(IRETURN); m.visitLabel(a); ints(m, 7); m.visitInsn(IRETURN); });
        method("back_switch", "I", m -> {
            Label top = new Label(), add = new Label(), end = new Label(); m.visitInsn(ICONST_0); m.visitVarInsn(ISTORE, 0); m.visitLabel(top); m.visitIincInsn(0, 1); m.visitVarInsn(ILOAD, 0);
            m.visitTableSwitchInsn(1, 4, end, top, add, top, top); m.visitLabel(add); m.visitIincInsn(0, 1); m.visitJumpInsn(GOTO, top); m.visitLabel(end); m.visitVarInsn(ILOAD, 0); m.visitInsn(IRETURN);
        });
        method("same_target", "I", m -> { Label a = new Label(); m.visitLdcInsn(Integer.MIN_VALUE); m.visitLookupSwitchInsn(a, new int[] {Integer.MIN_VALUE, 0}, new Label[] {a, a}); m.visitLabel(a); ints(m, 8); m.visitInsn(IRETURN); });
    }

    static void constants() {
        method("class_constant", "Ljava/lang/Object;", m -> { m.visitLdcInsn(Type.getType("[Ljava/lang/String;")); m.visitInsn(ARETURN); });
        method("ldc_nan", "I", m -> { m.visitLdcInsn(Float.intBitsToFloat(0x7fc12345)); m.visitMethodInsn(INVOKESTATIC, "java/lang/Float", "floatToRawIntBits", "(F)I", false); m.visitInsn(IRETURN); });
        method("ldc_nan_double", "J", m -> { m.visitLdcInsn(Double.longBitsToDouble(0x7ff8123456789abcL)); m.visitMethodInsn(INVOKESTATIC, "java/lang/Double", "doubleToRawLongBits", "(D)J", false); m.visitInsn(LRETURN); });
        method("odd_string", "I", m -> { m.visitLdcInsn("a\0b\ud800c\udc00\ud83d\ude00"); m.visitMethodInsn(INVOKEVIRTUAL, "java/lang/String", "hashCode", "()I", false); m.visitInsn(IRETURN); });
    }

    static void objects() {
        method("new_in_local", "I", m -> {
            // An object that is stored before its constructor runs.
            m.visitTypeInsn(NEW, "java/lang/StringBuilder"); m.visitInsn(DUP); m.visitVarInsn(ASTORE, 0); m.visitLdcInsn("abc"); m.visitMethodInsn(INVOKESPECIAL, "java/lang/StringBuilder", "<init>", "(Ljava/lang/String;)V", false);
            m.visitVarInsn(ALOAD, 0); m.visitMethodInsn(INVOKEVIRTUAL, "java/lang/StringBuilder", "length", "()I", false); m.visitInsn(IRETURN);
        });
        method("new_unused", "I", m -> { m.visitTypeInsn(NEW, "Raw"); ops(m, POP, ICONST_1, IRETURN); });
        method("multi_partial", "Ljava/lang/Object;", m -> { ints(m, 2, 3); m.visitMultiANewArrayInsn("[[[[I", 2); ops(m, ICONST_1, AALOAD, ICONST_2, AALOAD, ARETURN); });
        method("multi_one", "I", m -> { ints(m, 4); m.visitMultiANewArrayInsn("[J", 1); ops(m, ARRAYLENGTH, IRETURN); });
        method("cast_null", "Ljava/lang/Object;", m -> { m.visitInsn(ACONST_NULL); m.visitTypeInsn(CHECKCAST, "[[Ljava/lang/String;"); m.visitInsn(ARETURN); });
        method("instance_null", "I", m -> { m.visitInsn(ACONST_NULL); m.visitTypeInsn(INSTANCEOF, "java/lang/Object"); m.visitInsn(IRETURN); });
        method("array_method", "I", m -> { m.visitInsn(ICONST_3); m.visitIntInsn(NEWARRAY, T_INT); m.visitMethodInsn(INVOKEVIRTUAL, "[I", "clone", "()Ljava/lang/Object;", false); m.visitTypeInsn(CHECKCAST, "[I"); ops(m, ARRAYLENGTH, IRETURN); });
    }
}
