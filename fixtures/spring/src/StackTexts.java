import java.io.PrintWriter;
import java.io.StringWriter;
import java.lang.reflect.Modifier;
import java.util.EmptyStackException;
import java.util.Stack;

/** Stack traces for a PrintWriter, and small JDK classes that AspectJ uses. */
public class StackTexts {
    /** Prints the lines of a trace its own way. */
    static class Numbered extends PrintWriter {
        int calls;

        Numbered(StringWriter out) {
            super(out);
        }

        @Override
        public void write(String text, int offset, int length) {
            super.write(text.toUpperCase(), offset, length);
        }
    }

    static class Broken {
        static final int VALUE = Integer.parseInt("x");
    }

    static class Sheep implements Cloneable {
        String name = "Dolly";

        Sheep copy() throws CloneNotSupportedException {
            return (Sheep) clone();
        }
    }

    static class Rock {
        Object copy() throws CloneNotSupportedException {
            return clone();
        }
    }

    static void fail() {
        try {
            throw new IllegalStateException("inner");
        } catch (IllegalStateException e) {
            throw new RuntimeException("outer", e);
        }
    }

    public static void main(String[] args) throws Exception {
        try {
            fail();
        } catch (RuntimeException e) {
            StringWriter text = new StringWriter();
            PrintWriter writer = new PrintWriter(text, true);
            e.printStackTrace(writer);
            writer.println("end");
            System.out.print(text);
            StringWriter loud = new StringWriter();
            e.printStackTrace(new Numbered(loud));
            System.out.print(loud.toString().substring(0, 40));
            System.out.println();
        }
        try {
            System.out.println(Broken.VALUE);
        } catch (ExceptionInInitializerError e) {
            System.out.println("cause " + e.getException() + " " + (e.getException() == e.getCause()));
        }
        Stack<String> stack = new Stack<>();
        stack.push("a");
        stack.push("b");
        System.out.println(stack + " " + stack.peek() + " " + stack.pop() + " " + stack.search("a") + " " + stack.empty());
        stack.pop();
        try {
            stack.pop();
        } catch (EmptyStackException e) {
            System.out.println("empty " + e.getMessage());
        }
        System.out.println(Modifier.toString(Broken.class.getModifiers()) + "|"
            + Modifier.toString(Modifier.PUBLIC | Modifier.FINAL | Modifier.SYNCHRONIZED));
        System.out.println(new Sheep().copy().name);
        try {
            new Rock().copy();
        } catch (CloneNotSupportedException e) {
            System.out.println(e);
        }
        Double big = 2.5;
        Float small = 1.25f;
        Short few = Short.parseShort("-7");
        Byte tiny = (byte) 9;
        System.out.println(big.toString() + small.toString() + few.toString() + tiny.toString());
        System.out.println(Short.toString((short) -300) + Byte.toString((byte) -128));
    }
}
