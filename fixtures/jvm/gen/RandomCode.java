import java.nio.file.Files;
import java.nio.file.Path;
import java.util.ArrayList;
import java.util.List;
import java.util.Random;
import jdk.internal.org.objectweb.asm.ClassWriter;
import jdk.internal.org.objectweb.asm.Label;
import jdk.internal.org.objectweb.asm.MethodVisitor;
import jdk.internal.org.objectweb.asm.Opcodes;

/**
 * Writes classes of random but valid methods: RandomCode DIRECTORY SEED CLASSES METHODS.
 * A method keeps a stack and variables of the types I, J, F, D and int[], branches, loops, and catches.
 * main prints a hash of the results.
 */
public class RandomCode implements Opcodes {
    final Random r;
    final String owner;
    MethodVisitor m;
    /** The types on the stack, the last one on top. */
    final List<Character> stack = new ArrayList<>();
    // Variables 0-3: int, 4-7: long, 8-11: float, 12-15: double; array in 24, loop counters from 30.
    static final String TYPES = "IJFD";
    int loops;
    int budget;

    RandomCode(long seed, String owner) { r = new Random(seed); this.owner = owner; }

    static int slot(char t, int i) { return switch (t) { case 'I' -> i; case 'J' -> 4 + 2 * i; case 'F' -> 12 + i; default -> 16 + 2 * i; }; }
    static int offset(char t) { return TYPES.indexOf(t); }
    void push(char t) { stack.add(t); }
    char top(int depth) { return stack.size() > depth ? stack.get(stack.size() - 1 - depth) : ' '; }
    void pop(int n) { for (int i = 0; i < n; i++) stack.remove(stack.size() - 1); }

    static final int[] INTS = {0, 1, -1, 2, 31, 33, 255, 65536, Integer.MAX_VALUE, Integer.MIN_VALUE};

    void constant(char t) {
        switch (t) {
            case 'I' -> m.visitLdcInsn(r.nextInt(3) == 0 ? r.nextInt() : INTS[r.nextInt(INTS.length)]);
            case 'J' -> m.visitLdcInsn(r.nextInt(3) == 0 ? r.nextLong() : (long) INTS[r.nextInt(INTS.length)] << r.nextInt(40));
            case 'F' -> m.visitLdcInsn(switch (r.nextInt(6)) { case 0 -> Float.NaN; case 1 -> Float.POSITIVE_INFINITY; case 2 -> -0f; case 3 -> r.nextFloat(); default -> (float) (r.nextGaussian() * 1e10); });
            case 'D' -> m.visitLdcInsn(switch (r.nextInt(6)) { case 0 -> Double.NaN; case 1 -> Double.NEGATIVE_INFINITY; case 2 -> -0d; case 3 -> r.nextDouble(); default -> r.nextGaussian() * 1e20; });
        }
        push(t);
    }

    void value(char t) {
        if (r.nextInt(3) == 0) { constant(t); return; }
        m.visitVarInsn(ILOAD + offset(t), slot(t, r.nextInt(4)));
        push(t);
    }

    /** One random instruction that fits the stack as it is. */
    void step() {
        char a = top(0), b = top(1), c = top(2), d = top(3);
        boolean wideA = a == 'J' || a == 'D', wideB = b == 'J' || b == 'D';
        int choice = r.nextInt(12);
        if (stack.size() < 2 || choice == 0 && stack.size() < 12) { value(stack.isEmpty() || r.nextBoolean() ? TYPES.charAt(r.nextInt(4)) : a); return; }
        switch (choice) {
            case 1, 2, 3 -> {
                if (a != b) { convert(a); return; }
                int[] ops = {IADD, ISUB, IMUL, IDIV, IREM};
                m.visitInsn(ops[r.nextInt(5)] + offset(a));
                pop(1);
            }
            case 4 -> {
                if (a == 'I' && (b == 'I' || b == 'J')) { m.visitInsn(new int[] {ISHL, ISHR, IUSHR}[r.nextInt(3)] + (b == 'J' ? 1 : 0)); pop(1); }
                else if (a == b && (a == 'J')) { m.visitInsn(new int[] {LAND, LOR, LXOR}[r.nextInt(3)]); pop(1); }
                else convert(a);
            }
            case 5 -> {
                if (a == b && a == 'I') { m.visitInsn(new int[] {IAND, IOR, IXOR}[r.nextInt(3)]); pop(1); }
                else if (a == b) { m.visitInsn(a == 'J' ? LCMP : a == 'F' ? (r.nextBoolean() ? FCMPL : FCMPG) : r.nextBoolean() ? DCMPL : DCMPG); pop(2); push('I'); }
                else m.visitInsn(INEG + offset(a));
            }
            case 6 -> convert(a);
            case 7 -> { m.visitVarInsn(ISTORE + offset(a), slot(a, r.nextInt(4))); pop(1); }
            case 8 -> { // The stack instructions, in each form that the types allow.
                if (!wideA && !wideB) {
                    if (r.nextInt(3) == 0) { m.visitInsn(SWAP); pop(2); push(a); push(b); }
                    else if (r.nextBoolean()) { m.visitInsn(DUP_X1); pop(2); push(a); push(b); push(a); }
                    else if (c != ' ' && c != 'J' && c != 'D' && r.nextBoolean()) { m.visitInsn(DUP2_X1); pop(3); push(b); push(a); push(c); push(b); push(a); }
                    else { m.visitInsn(DUP2); push(b); push(a); }
                } else if (!wideA) { m.visitInsn(DUP_X2); pop(2); push(a); push(b); push(a); }
                else if (!wideB) { m.visitInsn(DUP2_X1); pop(2); push(a); push(b); push(a); }
                else { m.visitInsn(DUP2_X2); pop(2); push(a); push(b); push(a); }
            }
            case 9 -> { m.visitInsn(wideA ? POP2 : POP); pop(1); }
            case 10 -> { // Array element: the index is cut to the length most of the time.
                if (a != 'I') { convert(a); return; }
                if (r.nextInt(8) != 0) { m.visitIntInsn(BIPUSH, 7); m.visitInsn(IAND); }
                m.visitVarInsn(ALOAD, 24); m.visitInsn(SWAP);
                if (r.nextBoolean()) { m.visitInsn(IALOAD); }
                else { m.visitVarInsn(ILOAD, slot('I', r.nextInt(4))); m.visitInsn(IASTORE); pop(1); }
            }
            case 11 -> m.visitIincInsn(slot('I', r.nextInt(4)), r.nextInt(65536) - 32768);
            default -> value(a);
        }
        while (stack.size() > 14) { m.visitInsn(top(0) == 'J' || top(0) == 'D' ? POP2 : POP); pop(1); }
    }

    void convert(char a) {
        int[][] all = {{INEG, I2B, I2C, I2S, I2L, I2F, I2D}, {LNEG, L2I, L2F, L2D}, {FNEG, F2I, F2L, F2D}, {DNEG, D2I, D2L, D2F}};
        String[] to = {"IIIIJFD", "JIFD", "FIJD", "DIJF"};
        int k = r.nextInt(all[offset(a)].length);
        m.visitInsn(all[offset(a)][k]);
        pop(1);
        push(to[offset(a)].charAt(k));
    }

    /** Leaves the stack as it found it, but the values may differ. */
    void block(int depth) {
        int steps = 3 + r.nextInt(12);
        List<Character> before = new ArrayList<>(stack);
        for (int i = 0; i < steps; i++) {
            if (depth < 4 && budget > 0 && r.nextInt(6) == 0) { budget--; compound(depth + 1); } else step();
        }
        fit(before);
    }

    /** Makes the stack hold these types again. */
    void fit(List<Character> want) {
        int same = 0;
        while (same < stack.size() && same < want.size() && stack.get(same).equals(want.get(same))) same++;
        while (stack.size() > same) { char t = top(0); if (r.nextBoolean()) m.visitVarInsn(ISTORE + offset(t), slot(t, r.nextInt(4))); else m.visitInsn(t == 'J' || t == 'D' ? POP2 : POP); pop(1); }
        while (stack.size() < want.size()) value(want.get(stack.size()));
    }

    void compound(int depth) {
        switch (r.nextInt(4)) {
            case 0, 1 -> { // A condition with values below it on the stack.
                Label other = new Label(), end = new Label();
                value('I');
                if (r.nextBoolean()) { value('I'); m.visitJumpInsn(IF_ICMPEQ + r.nextInt(6), other); pop(2); } else { m.visitJumpInsn(IFEQ + r.nextInt(6), other); pop(1); }
                List<Character> before = new ArrayList<>(stack);
                block(depth); m.visitJumpInsn(GOTO, end);
                m.visitLabel(other); stack.clear(); stack.addAll(before);
                block(depth); m.visitLabel(end);
            }
            case 2 -> { // A loop that runs a few times.
                if (depth > 3) return;
                Label top = new Label(); int counter = 30 + loops++;
                m.visitIntInsn(BIPUSH, 2 + r.nextInt(5)); m.visitVarInsn(ISTORE, counter);
                m.visitLabel(top); block(depth); m.visitIincInsn(counter, -1); m.visitVarInsn(ILOAD, counter); m.visitJumpInsn(IFGT, top);
            }
            case 3 -> { // The handler starts with only the exception, so save the stack first.
                List<Character> before = new ArrayList<>(stack);
                fit(List.of());
                Label from = new Label(), to = new Label(), handler = new Label(), end = new Label();
                m.visitTryCatchBlock(from, to, handler, r.nextInt(3) == 0 ? "java/lang/ArithmeticException" : r.nextBoolean() ? "java/lang/RuntimeException" : null);
                m.visitLabel(from); value('I'); block(depth); m.visitVarInsn(ISTORE, 0); pop(1); m.visitInsn(NOP); m.visitLabel(to); m.visitJumpInsn(GOTO, end);
                m.visitLabel(handler); m.visitInsn(POP); m.visitIincInsn(1, 77); block(depth);
                m.visitLabel(end);
                fit(before);
            }
        }
    }

    void method(ClassWriter cw, String name) {
        m = cw.visitMethod(ACC_STATIC, name, "(IIJF)J", null, null);
        m.visitCode();
        loops = 0; budget = 14; stack.clear();
        m.visitVarInsn(FLOAD, 4); m.visitVarInsn(FSTORE, slot('F', 0)); m.visitVarInsn(LLOAD, 2); m.visitVarInsn(LSTORE, 26);
        for (int i = 2; i < 4; i++) { m.visitVarInsn(ILOAD, 0); m.visitVarInsn(ISTORE, i); }
        for (int i = 0; i < 4; i++) { m.visitVarInsn(LLOAD, 26); m.visitVarInsn(LSTORE, slot('J', i)); }
        for (int i = 1; i < 4; i++) { m.visitVarInsn(FLOAD, slot('F', 0)); m.visitVarInsn(FSTORE, slot('F', i)); }
        for (int i = 0; i < 4; i++) { m.visitVarInsn(ILOAD, 1); m.visitInsn(I2D); m.visitVarInsn(DSTORE, slot('D', i)); }
        m.visitIntInsn(BIPUSH, 8); m.visitIntInsn(NEWARRAY, T_INT); m.visitVarInsn(ASTORE, 24);
        for (int i = 0; i < 6; i++) { block(0); if (r.nextBoolean()) compound(0); }
        fit(List.of());
        // Mix every variable into the result.
        m.visitInsn(LCONST_0);
        for (char t : TYPES.toCharArray()) for (int i = 0; i < 4; i++) {
            m.visitLdcInsn(31L); m.visitInsn(LMUL); m.visitVarInsn(ILOAD + offset(t), slot(t, i));
            switch (t) {
                case 'I' -> m.visitInsn(I2L);
                case 'F' -> { m.visitMethodInsn(INVOKESTATIC, "java/lang/Float", "floatToIntBits", "(F)I", false); m.visitInsn(I2L); }
                case 'D' -> m.visitMethodInsn(INVOKESTATIC, "java/lang/Double", "doubleToLongBits", "(D)J", false);
                default -> {}
            }
            m.visitInsn(LADD);
        }
        for (int i = 0; i < 8; i++) { m.visitLdcInsn(31L); m.visitInsn(LMUL); m.visitVarInsn(ALOAD, 24); m.visitIntInsn(BIPUSH, i); m.visitInsn(IALOAD); m.visitInsn(I2L); m.visitInsn(LADD); }
        m.visitInsn(LRETURN);
        m.visitMaxs(0, 0);
        m.visitEnd();
    }

    public static void main(String[] args) throws Exception {
        long seed = Long.parseLong(args[1]);
        int classes = Integer.parseInt(args[2]), methods = Integer.parseInt(args[3]);
        ClassWriter all = new ClassWriter(ClassWriter.COMPUTE_FRAMES | ClassWriter.COMPUTE_MAXS);
        all.visit(V21, ACC_PUBLIC | ACC_SUPER, "Random" + seed, null, "java/lang/Object", null);
        MethodVisitor main = all.visitMethod(ACC_PUBLIC | ACC_STATIC, "main", "([Ljava/lang/String;)V", null, null);
        main.visitCode();
        for (int k = 0; k < classes; k++) {
            String owner = "Random" + seed + "c" + k;
            RandomCode code = new RandomCode(seed * 1000 + k, owner);
            ClassWriter cw = new ClassWriter(ClassWriter.COMPUTE_FRAMES | ClassWriter.COMPUTE_MAXS);
            cw.visit(V21, ACC_PUBLIC | ACC_SUPER, owner, null, "java/lang/Object", null);
            for (int i = 0; i < methods; i++) code.method(cw, "m" + i);
            cw.visitEnd();
            Files.write(Path.of(args[0], owner + ".class"), cw.toByteArray());
            for (int i = 0; i < methods; i++) {
                int[] a = {3, -7, Integer.MIN_VALUE};
                for (int j = 0; j < 3; j++) {
                    Label from = new Label(), to = new Label(), handler = new Label(), end = new Label();
                    main.visitTryCatchBlock(from, to, handler, "java/lang/RuntimeException");
                    main.visitFieldInsn(GETSTATIC, "java/lang/System", "out", "Ljava/io/PrintStream;"); main.visitVarInsn(ASTORE, 1);
                    main.visitLabel(from);
                    main.visitLdcInsn(a[j]); main.visitLdcInsn(i); main.visitLdcInsn((long) a[j] * 0x123456789L); main.visitLdcInsn(a[j] * 0.37f);
                    main.visitMethodInsn(INVOKESTATIC, owner, "m" + i, "(IIJF)J", false); main.visitVarInsn(LSTORE, 2);
                    main.visitVarInsn(ALOAD, 1); main.visitVarInsn(LLOAD, 2); main.visitMethodInsn(INVOKEVIRTUAL, "java/io/PrintStream", "println", "(J)V", false);
                    main.visitLabel(to); main.visitJumpInsn(GOTO, end); main.visitLabel(handler); main.visitVarInsn(ASTORE, 4);
                    main.visitVarInsn(ALOAD, 1); main.visitVarInsn(ALOAD, 4); main.visitMethodInsn(INVOKEVIRTUAL, "java/lang/Object", "toString", "()Ljava/lang/String;", false); main.visitMethodInsn(INVOKEVIRTUAL, "java/io/PrintStream", "println", "(Ljava/lang/String;)V", false);
                    main.visitLabel(end);
                }
            }
        }
        main.visitInsn(RETURN); main.visitMaxs(0, 0); main.visitEnd(); all.visitEnd();
        Files.write(Path.of(args[0], "Random" + seed + ".class"), all.toByteArray());
    }
}
