package app;

import geo.Point;
import geo.Shape;
import geo.Square;

public class Main {
    public static void main(String[] args) {
        Shape s = new Square(3);
        System.out.println(s.area());
        System.out.println(s.describe());
        System.out.println(s.tag);
        Square q = new Square(4);
        System.out.println(q.diag());
        Shape c = new Circle(2);
        System.out.println(c.area());
        System.out.println(c.tag);
        Point p = new Point(4, 5);
        System.out.println(p.sum());
        System.out.println(p.x);
        System.out.println(Shape.base());
        System.out.println(Shape.count);
    }
}
