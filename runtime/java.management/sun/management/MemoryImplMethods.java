package sun.management;

import java.lang.management.MemoryUsage;

/** A method that replaces the native one of <code>MemoryImpl</code>. See the README of these sources. */
final class MemoryImplMethods {
    static MemoryUsage getMemoryUsage0(MemoryImpl memory, boolean isHeap) {
        if (!isHeap) {
            // Its code and tables are part of the program.
            return new MemoryUsage(0, 0, 0, -1);
        }
        Runtime runtime = Runtime.getRuntime();
        long committed = runtime.totalMemory();
        return new MemoryUsage(0, Math.max(0, committed - runtime.freeMemory()), committed, -1);
    }
}
