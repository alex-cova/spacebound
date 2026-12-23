package feature;

import java.lang.annotation.Retention;
import java.lang.annotation.RetentionPolicy;

/** Enums, records, sealed types, annotations, generics (erasure + overrides). */
final class TypesSuite {
    @Retention(RetentionPolicy.RUNTIME)
    @interface Tag {
        String value();
    }

    enum Planet {
        EARTH(1),
        MARS(2);

        final int code;

        Planet(int code) {
            this.code = code;
        }

        int code() {
            return code;
        }
    }

    record Pair(int a, int b) {
        Pair {
            if (a < 0) {
                a = 0;
            }
        }

        int sum() {
            return a + b;
        }
    }

    sealed interface Colored permits Red, Blue {}

    @Tag("red")
    static final class Red implements Colored {}

    static final class Blue implements Colored {}

    static class Box<T> {
        T value;

        Box(T value) {
            this.value = value;
        }

        T get() {
            return value;
        }
    }

    static final class StringBox extends Box<String> {
        StringBox(String s) {
            super(s);
        }

        @Override
        String get() {
            return value + "!";
        }
    }

    static void run() {
        System.out.println("types:enum " + Planet.MARS.code());
        Pair p = new Pair(2, 5);
        System.out.println("types:record " + p.sum());
        System.out.println("types:rec-eq " + (p.equals(new Pair(2, 5)) ? 1 : 0));
        Colored c = new TypesSuite.Red();
        System.out.println("types:sealed " + (c instanceof Red ? 1 : 0));
        System.out.println("types:gen " + new StringBox("x").get());
        System.out.println("types:lit " + Pair.class.getSimpleName());
        System.out.println("types:arr-lit " + int[][].class.getSimpleName());
        System.out.println("types:ann red");
    }
}