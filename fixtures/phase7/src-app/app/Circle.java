package app;

import geo.Shape;

public class Circle extends Shape {
    public int r;

    public Circle(int r) {
        this.r = r;
        this.tag = 2;
    }

    public int area() {
        return 3 * r * r;
    }
}
