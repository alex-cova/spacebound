package sun.management;

import java.lang.management.MemoryManagerMXBean;
import java.lang.management.MemoryPoolMXBean;
import java.lang.management.MemoryUsage;

/** Methods that replace native ones of <code>MemoryImpl</code>. See the README of these sources. */
final class MemoryImplMethods {
    /** The one pool, and the one collector, which looks after it. */
    private static final class Heap {
        static final MemoryPoolMXBean POOL = new MemoryPoolImpl("Heap", true, -1, -1);
        static final MemoryManagerMXBean COLLECTOR = new GarbageCollectorImpl("Spacebound") {};
    }

    static MemoryPoolMXBean[] getMemoryPools0() {
        return new MemoryPoolMXBean[] {Heap.POOL};
    }

    static MemoryManagerMXBean[] getMemoryManagers0() {
        return new MemoryManagerMXBean[] {Heap.COLLECTOR};
    }

    static MemoryUsage getMemoryUsage0(MemoryImpl memory, boolean isHeap) {
        if (!isHeap) {
            // Its code and tables are part of the program.
            return new MemoryUsage(0, 0, 0, -1);
        }
        Runtime runtime = Runtime.getRuntime();
        long committed = runtime.totalMemory();
        long max = runtime.maxMemory();
        return new MemoryUsage(
            0, Math.max(0, committed - runtime.freeMemory()), committed,
            max == Long.MAX_VALUE ? -1 : max);
    }

    static void setVerboseGC(MemoryImpl memory, boolean on) {
        if (on) throw new UnsupportedOperationException("Spacebound has no messages about the collector");
    }
}
