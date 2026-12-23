package feature;

import java.util.function.Consumer;
import java.util.function.Function;
import java.util.function.IntUnaryOperator;
import java.util.function.Supplier;

/** Method-handle kinds: private static/virtual, ctor, bound, and bridges. */
final class LambdaEdgeSuite {
    private final String tag;

    private LambdaEdgeSuite(String tag) {
        this.tag = tag;
    }

    private static String staticTag() {
        return "st";
    }

    private String instTag() {
        return tag;
    }

    static void run() {
        Supplier<String> st = LambdaEdgeSuite::staticTag;
        LambdaEdgeSuite host = new LambdaEdgeSuite("in");
        Supplier<String> virt = host::instTag;
        System.out.println("lam:st " + st.get());
        System.out.println("lam:in " + virt.get());
        Supplier<PrivateBox> mk = PrivateBox::new;
        System.out.println("lam:new " + mk.get().n());
        Function<String, String> id = s -> s + host.instTag();
        System.out.println("lam:cap " + id.apply("x"));
        IntUnaryOperator add1 = x -> x + 1;
        System.out.println("lam:prim " + add1.applyAsInt(5));
        Consumer<StringBuilder> mut = sb -> sb.append('z');
        StringBuilder buf = new StringBuilder("q");
        mut.accept(buf);
        System.out.println("lam:mut " + buf.length());
        Runnable combo = () -> System.out.println("lam:run " + (st.get() + virt.get()));
        combo.run();
    }

    private static final class PrivateBox {
        private PrivateBox() {}

        int n() {
            return 3;
        }
    }
}