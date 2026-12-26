package java.lang;

import java.util.Objects;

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
            String type = traceText(error, i, 0);
            trace[i] = new StackTraceElement(
                    null, moduleOf(type), null, type, traceText(error, i, 1), traceText(error, i, 2), traceLine(error, i));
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

    private static String moduleOf(String type) {
        try {
            return Class.forName(type, false, null).getModule().getName();
        } catch (ClassNotFoundException e) {
            return null;
        }
    }
}
