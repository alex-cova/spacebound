package shop;

import static org.springframework.expression.ExpressionParser.call;
import static org.springframework.expression.ExpressionParser.make;
import static org.springframework.expression.ExpressionParser.read;

import java.lang.annotation.Retention;
import java.lang.annotation.RetentionPolicy;
import java.lang.reflect.InvocationTargetException;
import java.util.*;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.atomic.AtomicInteger;

/** Calls methods of the JDK that no code names, only the expressions. */
public class Expressions {
    @Retention(RetentionPolicy.RUNTIME)
    @interface Value { String value(); }

    @Retention(RetentionPolicy.RUNTIME)
    @interface Listener { String condition(); }

    enum Size { SMALL, LARGE }

    @Value("#{name.toUpperCase().repeat(2).strip() + name.bytes.length + name.empty}")
    String text;
    @Value("#{'%s and %s'.formatted('a', 'b') + T(String).join('-', names)}")
    String joined;
    @Value("#{T(Math).max(3, 4) + T(java.lang.Math).PI + T(Integer).MAX_VALUE + T(Boolean).TRUE}")
    String numbers;
    @Value("#{T(java.util.concurrent.TimeUnit).SECONDS.toMillis(3) + T(System).lineSeparator()}")
    String statics;
    @Value("#{new java.util.StringJoiner(',').add('x').length() + new StringBuilder('abc').reverse()}")
    String made;
    @Value("#{names.subList(0, 1).lastIndexOf('b') + names.stream().toList() + ages.navigableKeySet().descendingSet()}")
    String collections;
    @Value("#{size.ordinal() + size.declaringClass.simpleName + counter.incrementAndGet() + counter.addAndGet(5)}")
    String values;
    @Value("no.expression().hypot(1)")
    String plain;
    @Listener(condition = "#event.name.startsWith('a') and #event.count.compareTo(2) > 0")
    void on() {}

    static void show(String text, Object value) {
        System.out.println(text + " = " + value + (value == null ? "" : " " + value.getClass().getName()));
    }

    public static void main(String[] args) throws Exception {
        String name = " ada ";
        List<String> names = new ArrayList<>(List.of("a", "b", "a"));
        TreeMap<String, Integer> ages = new TreeMap<>(Map.of("ada", 36, "al", 41));
        show("toUpperCase", call(name, "toUpperCase"));
        show("repeat", call(name, "repeat", 2));
        show("strip", call(name, "strip"));
        show("bytes", ((byte[]) read(name, "bytes")).length);
        show("empty", read(name, "empty"));
        show("formatted", call("%s and %s", "formatted", "a", "b"));
        show("startsWith", call(name, "startsWith", " a"));
        show("join", call(Class.forName("java.lang.String"), "join", "-", names));
        show("max", call(Class.forName("java.lang.Math"), "max", 3, 4));
        show("PI", read(Class.forName("java.lang.Math"), "PI"));
        show("MAX_VALUE", read(Class.forName("java.lang.Integer"), "MAX_VALUE"));
        show("TRUE", read(Class.forName("java.lang.Boolean"), "TRUE"));
        show("lineSeparator", ((String) call(Class.forName("java.lang.System"), "lineSeparator")).length());
        show("toMillis", call(read(Class.forName("java.util.concurrent.TimeUnit"), "SECONDS"), "toMillis", 3L));
        show("same class", Class.forName("java.util.concurrent.TimeUnit") == TimeUnit.SECONDS.getDeclaringClass());
        show("StringJoiner", call(call(make("java.util.StringJoiner", ","), "add", "x"), "length"));
        show("StringBuilder", call(make("java.lang.StringBuilder", "abc"), "reverse"));
        show("lastIndexOf", call(names, "lastIndexOf", "a"));
        show("subList", call(call(names, "subList", 0, 1), "lastIndexOf", "b"));
        show("stream", call(call(names, "stream"), "toList"));
        show("descendingSet", call(call(ages, "navigableKeySet"), "descendingSet"));
        show("ordinal", call(Size.LARGE, "ordinal"));
        show("declaringClass", ((Class<?>) read(Size.LARGE, "declaringClass")).getSimpleName());
        AtomicInteger counter = new AtomicInteger(7);
        show("incrementAndGet", call(counter, "incrementAndGet"));
        show("addAndGet", call(counter, "addAndGet", 5));
        show("compareTo", call(3, "compareTo", 2));
        show("compareTo", call(3L, "compareTo", 4L));
        show("getClass", call(name, "getClass"));
        Properties file = new Properties();
        file.load(Expressions.class.getResourceAsStream("/values.properties"));
        String found = file.getProperty("found");
        show(found, call(names, found.substring(found.indexOf('.') + 1, found.indexOf('(')), "b"));
        try {
            call(name, "repeat", -1);
        } catch (InvocationTargetException e) {
            System.out.println(e.getCause());
        }
        System.out.println(call("a", "noSuchMethod"));
    }
}
