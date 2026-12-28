package java.lang;

import java.io.IOException;
import java.io.ObjectInputStream;
import java.io.ObjectOutputStream;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.Collections;
import java.util.List;
import java.util.Objects;
import jdk.internal.misc.Unsafe;

/** Methods of <code>Throwable</code>, whose traces are in the runtime. See the README of these sources. */
final class ThrowableMethods {
    private static native int traceLength(Throwable error);

    /** The class, the method or the file of a frame. */
    private static native String traceText(Throwable error, int frame, int part);

    private static native int traceLine(Throwable error, int frame);

    private static native void setTrace(Throwable error, String[] texts, int[] lines);

    static StackTraceElement[] getStackTrace(Throwable error) {
        StackTraceElement[] trace = new StackTraceElement[traceLength(error)];
        for (int i = 0; i < trace.length; i++) {
            trace[i] = frame(traceText(error, i, 0), traceText(error, i, 1), traceText(error, i, 2), traceLine(error, i));
        }
        return trace;
    }

    static void setStackTrace(Throwable error, StackTraceElement[] trace) {
        String[] texts = new String[3 * trace.length];
        int[] lines = new int[trace.length];
        for (int i = 0; i < trace.length; i++) {
            StackTraceElement frame = Objects.requireNonNull(trace[i], "stackTrace[" + i + "]");
            texts[3 * i] = frame.getClassName();
            texts[3 * i + 1] = frame.getMethodName();
            texts[3 * i + 2] = frame.getFileName();
            lines[i] = frame.getLineNumber();
        }
        setTrace(error, texts, lines);
    }

    private static native String serialMessage(Throwable error);

    /** The cause, or the exception itself while it has none. */
    private static native Throwable serialCause(Throwable error);

    private static native boolean hasNoSuppressed(Throwable error);

    private static native void restore(
            Throwable error, String message, Throwable cause, boolean isTraced, boolean isSuppressible);

    static void writeObject(Throwable error, ObjectOutputStream out) throws IOException {
        ObjectOutputStream.PutField fields = out.putFields();
        fields.put("detailMessage", serialMessage(error));
        fields.put("cause", serialCause(error));
        fields.put("stackTrace", getStackTrace(error));
        Throwable[] suppressed = error.getSuppressed();
        fields.put("suppressedExceptions", hasNoSuppressed(error) ? null
                : suppressed.length == 0 ? Collections.emptyList() : new ArrayList<>(Arrays.asList(suppressed)));
        out.writeFields();
    }

    static void readObject(Throwable error, ObjectInputStream in) throws IOException, ClassNotFoundException {
        ObjectInputStream.GetField fields = in.readFields();
        StackTraceElement[] trace = (StackTraceElement[]) fields.get("stackTrace", null);
        List<?> suppressed = (List<?>) fields.get("suppressedExceptions", null);
        restore(error, (String) fields.get("detailMessage", null), (Throwable) fields.get("cause", null), true,
                suppressed != null);
        setStackTrace(error, trace == null ? new StackTraceElement[0] : trace);
        if (suppressed != null) {
            for (Object each : suppressed) {
                error.addSuppressed((Throwable) each);
            }
        }
    }

    /** A frame that says where its class is from, and prints as one of the JVM does. */
    private static StackTraceElement frame(String type, String method, String file, int line) {
        String loader = "app";
        String module = null;
        String version = null;
        try {
            Class<?> declaring = Class.forName(type, false, null);
            ClassLoader found = declaring.getClassLoader();
            loader = found == null ? null : found.getName();
            module = declaring.getModule().getName();
            version = module == null ? null : System.getProperty("java.version");
        } catch (ClassNotFoundException e) {
            // A class of the program.
        }
        StackTraceElement frame = new StackTraceElement(loader, module, version, type, method, file, line);
        // It prints neither the JDK's own loaders nor the version of the JDK's modules.
        Frames.UNSAFE.putByte(frame, Frames.FORMAT, (byte) (module == null ? 1 : 3));
        return frame;
    }

    private static final class Frames {
        static final Unsafe UNSAFE = Unsafe.getUnsafe();
        static final long FORMAT = UNSAFE.objectFieldOffset(StackTraceElement.class, "format");
    }
}
