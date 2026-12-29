package sun.management;

/** Methods that replace native ones of <code>GarbageCollectorImpl</code>. See the README of these sources. */
final class GarbageCollectorImplMethods {
    /** The value for a time that is not known: collections are counted, but not measured. */
    static long getCollectionTime(GarbageCollectorImpl collector) {
        return -1;
    }
}
