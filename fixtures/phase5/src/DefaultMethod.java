interface Greeter {
    default int value() {
        return 7;
    }
}

class GreeterImpl implements Greeter {}

class Sub extends GreeterImpl {
    @Override
    public int value() {
        return 9;
    }
}

public class DefaultMethod {
    public static void main(String[] args) {
        Greeter g = new GreeterImpl();
        System.out.println(g.value());
        GreeterImpl impl = new GreeterImpl();
        System.out.println(impl.value());
        Greeter subRef = new Sub();
        System.out.println(subRef.value());
        GreeterImpl asImpl = new Sub();
        System.out.println(asImpl.value());
        Sub sub = new Sub();
        System.out.println(sub.value());
    }
}
