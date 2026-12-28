import java.lang.annotation.Repeatable;
import java.lang.annotation.Retention;
import java.lang.annotation.RetentionPolicy;
import java.lang.reflect.InvocationHandler;
import java.lang.reflect.Proxy;
import java.util.Arrays;
import java.util.List;
import jdk.jfr.Category;
import jdk.jfr.DataAmount;
import jdk.jfr.Event;
import jdk.jfr.Label;
import jdk.jfr.Name;
import jdk.jfr.StackTrace;

/** Events of the flight recorder, which a native program does not have, and repeated annotations. */
public class RecordedEvents {
    @Name("shop.Order")
    @Label("Order")
    @Category("Shop")
    @StackTrace(false)
    static class Order extends Event {
        @Label("Id")
        int id;

        @DataAmount
        long size;
    }

    @Repeatable(Tags.class)
    @Retention(RetentionPolicy.RUNTIME)
    @interface Tag {
        String value();
    }

    @Retention(RetentionPolicy.RUNTIME)
    @interface Tags {
        Tag[] value();
    }

    @Tag("a")
    static class One {}

    @Tag("a")
    @Tag("b")
    static class Two {}

    public static void main(String[] args) {
        var order = new Order();
        order.id = 1;
        order.begin();
        order.size = 5;
        order.end();
        System.out.println(order.isEnabled() + " " + order.shouldCommit());
        if (order.shouldCommit()) {
            order.commit();
        }
        for (var type : List.of(One.class, Two.class, String.class)) {
            System.out.println(Arrays.stream(type.getAnnotationsByType(Tag.class)).map(Tag::value).toList());
            System.out.println(type.isAnnotationPresent(Tag.class));
        }
        var tag = One.class.getAnnotation(Tag.class);
        var handler = Proxy.getInvocationHandler(tag);
        System.out.println(Proxy.isProxyClass(tag.getClass()) + " " + handler.getClass().getName());
        for (var name : List.of("value", "toString", "annotationType")) {
            System.out.println(answer(handler, tag, name));
        }
        System.out.println(Tag.class.getAnnotation(Repeatable.class).value().getSimpleName());
    }

    static Object answer(InvocationHandler handler, Object on, String name) {
        try {
            return handler.invoke(on, Tag.class.getMethod(name), null);
        } catch (Throwable e) {
            return e;
        }
    }
}
