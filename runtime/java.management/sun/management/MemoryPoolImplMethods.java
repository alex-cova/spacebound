package sun.management;

import java.lang.management.MemoryManagerMXBean;
import java.lang.management.MemoryUsage;

/** Methods that replace native ones of <code>MemoryPoolImpl</code>. The heap is the only pool. See the README of these sources. */
final class MemoryPoolImplMethods {
    static MemoryUsage getUsage0(MemoryPoolImpl pool) {
        return MemoryImplMethods.getMemoryUsage0(null, true);
    }

    static MemoryUsage getPeakUsage0(MemoryPoolImpl pool) {
        throw new UnsupportedOperationException("Spacebound does not measure the most that the heap had");
    }

    static void resetPeakUsage0(MemoryPoolImpl pool) {
        throw new UnsupportedOperationException("Spacebound does not measure the most that the heap had");
    }

    /** Null says that a pool does not support it. */
    static MemoryUsage getCollectionUsage0(MemoryPoolImpl pool) {
        return null;
    }

    static MemoryManagerMXBean[] getMemoryManagers0(MemoryPoolImpl pool) {
        return MemoryImplMethods.getMemoryManagers0();
    }

    // The pool says that it has no thresholds, so nothing calls these.

    static void setUsageThreshold0(MemoryPoolImpl pool, long current, long threshold) {
        throw new UnsupportedOperationException("Usage threshold is not supported");
    }

    static void setCollectionThreshold0(MemoryPoolImpl pool, long current, long threshold) {
        throw new UnsupportedOperationException("CollectionUsage threshold is not supported");
    }

    static void setPoolUsageSensor(MemoryPoolImpl pool, Sensor sensor) {
        throw new UnsupportedOperationException("Usage threshold is not supported");
    }

    static void setPoolCollectionSensor(MemoryPoolImpl pool, Sensor sensor) {
        throw new UnsupportedOperationException("CollectionUsage threshold is not supported");
    }
}
