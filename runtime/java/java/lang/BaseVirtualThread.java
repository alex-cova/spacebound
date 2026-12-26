package java.lang;

/** The kind of threads for which <code>Thread.isVirtual</code> holds. See the README of these sources. */
abstract sealed class BaseVirtualThread extends Thread permits VirtualThread {
    BaseVirtualThread(String name, int characteristics, Runnable task) {
        super(ThreadMethods.virtualThreadGroup(), name, characteristics, task, 0, null);
    }
}
