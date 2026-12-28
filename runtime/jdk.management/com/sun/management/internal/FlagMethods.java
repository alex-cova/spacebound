package com.sun.management.internal;

import java.util.Collections;
import java.util.List;

/** Methods that replace native ones of <code>Flag</code>: a native program has no options of a JVM. See the README of these sources. */
final class FlagMethods {
    static String[] getAllFlagNames() {
        return new String[0];
    }

    static List<Flag> getFlags(String[] names, int count) {
        return Collections.emptyList();
    }

    static int getFlags(String[] names, Flag[] flags, int count) {
        return 0;
    }

    static int getInternalFlagCount() {
        return 0;
    }

    static void initialize() {}

    // There is no flag that they could set, so nothing calls these.

    static void setLongValue(String name, long value) {
        throw new IllegalArgumentException("VM option \"" + name + "\" does not exist");
    }

    static void setDoubleValue(String name, double value) {
        throw new IllegalArgumentException("VM option \"" + name + "\" does not exist");
    }

    static void setBooleanValue(String name, boolean value) {
        throw new IllegalArgumentException("VM option \"" + name + "\" does not exist");
    }

    static void setStringValue(String name, String value) {
        throw new IllegalArgumentException("VM option \"" + name + "\" does not exist");
    }
}
