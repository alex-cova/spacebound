package java.lang;

import java.util.Arrays;

/** Asks the system about a process. */
final class ProcessHandleImpl$InfoMethods {
    static void info0(ProcessHandleImpl.Info info, long pid) {
        String[] texts = texts(pid);
        if (texts == null) {
            return;
        }
        info.user = texts[0];
        info.command = texts[1];
        if (texts.length > 2) {
            info.arguments = Arrays.copyOfRange(texts, 3, texts.length);
        }
        info.startTime = start(pid);
        info.totalTime = time(pid);
    }

    /** The user, the program, and what the program got as arguments if known, its name first. */
    private static native String[] texts(long pid);

    private static native long start(long pid);

    /** In nanoseconds, or -1. */
    private static native long time(long pid);
}
