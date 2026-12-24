package org.apache.commons.logging;

/** Compile-time signatures only; never passed to Spacebound. */
public abstract class LogFactory {
    public static Log getLog(Class<?> key) {
        throw new UnsupportedOperationException();
    }

    public static Log getLog(String key) {
        throw new UnsupportedOperationException();
    }
}
