package app;

import dep.Mark;

/** Nothing here looks up a member, which could be what keeps the data of a class. */
public class Bare {
    public static void main(String[] args) {
        Mark mark = dep.Bare.one().getClass().getAnnotation(Mark.class);
        System.out.println(mark == null ? "none" : mark.value());
    }
}
