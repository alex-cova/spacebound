package org.optional;

/** Compiled against, then left out of the class path. */
public class Widget {
    public static int count = 3;
    public String name = "widget";

    public Widget() {}

    public static Widget make(int size, long weight) {
        return new Widget();
    }

    public String describe(String prefix, double scale) {
        return prefix + name + scale;
    }
}
