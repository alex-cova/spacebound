package shapes;

import java.util.Objects;

public abstract class Shape implements Named, Comparable<Shape> {
    public static final int CORNERS = 7;
    public static final String KIND = "shape";
    public static final Shape UNIT = new Square(1);
    public static int made;

    public final int number;
    public String label;
    public double weight = 1.5;
    public Shape next;
    public int[] marks = {1, 2};
    /** Has the name of a method. */
    public int area = -1;

    protected Shape() { number = ++made; }

    public abstract double area();

    public Shape copy() { return this; }

    public static Shape of(int size) { return new Square(size); }

    public static Shape hidden() { return new Blob(); }

    @Override public int compareTo(Shape other) { return Double.compare(area(), other.area()); }

    @Override public String toString() { return name() + " " + area(); }

    @Override public boolean equals(Object other) { return other instanceof Shape shape && shape.toString().equals(toString()); }

    @Override public int hashCode() { return Objects.hash(name(), area()); }

    /** What only this package names. */
    static class Blob extends Circle {
        Blob() { super(2); }

        @Override public String name() { return "blob"; }
    }

    public enum Style {
        PLAIN, DOTTED { @Override public String sign() { return "."; } };

        public String sign() { return "-"; }
    }

    /** Has the name of a type that the code for Swift uses, and one that hides another class. */
    public static class Data {
        public static class Circle {
            public shapes.Circle outer(shapes.Circle circle) { return circle; }
        }
    }

    public static final class Builder {
        private final StringBuilder text = new StringBuilder();
        private Style style = Style.PLAIN;

        public Builder add(CharSequence part) { text.append(part).append(style.sign()); return this; }

        public Builder style(Style style) { this.style = style; return this; }

        public String build() { return text.toString(); }
    }
}
