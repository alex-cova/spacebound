package sun.management;

import java.lang.management.MemoryPoolMXBean;

/** Methods that replace native ones of <code>MemoryManagerImpl</code>. See the README of these sources. */
final class MemoryManagerImplMethods {
    static MemoryPoolMXBean[] getMemoryPools0(MemoryManagerImpl manager) {
        return MemoryImplMethods.getMemoryPools0();
    }
}
