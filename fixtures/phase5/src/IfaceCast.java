/// checkcast and instanceof against an interface, including a subclass
/// that inherits the interface.
public class IfaceCast {
    interface Marker {
        int n();
    }

    static class Box implements Marker {
        public int n() { return 7; }
    }

    static class Sub extends Box {}

    public static void main(String[] args) {
        Object box = new Box();
        Object sub = new Sub();
        System.out.println(((Marker) box).n());
        System.out.println(box instanceof Marker ? 1 : 0);
        System.out.println(box instanceof Box ? 1 : 0);
        System.out.println(sub instanceof Marker ? 1 : 0);
        System.out.println(((Marker) sub).n());
        System.out.println(box instanceof String ? 1 : 0);
    }
}
