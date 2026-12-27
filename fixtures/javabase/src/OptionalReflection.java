import java.lang.reflect.Array;
import java.lang.reflect.Constructor;
import java.lang.reflect.Field;
import java.lang.reflect.Method;
import java.lang.reflect.Modifier;
import java.lang.reflect.Parameter;
import java.util.List;
import java.util.Optional;
import java.util.OptionalDouble;
import java.util.OptionalInt;
import java.util.OptionalLong;
import java.util.concurrent.atomic.AtomicInteger;
import java.util.stream.Collectors;
import java.util.stream.IntStream;

/** Optional values, reflected arrays and members, and method handles of runtime classes. */
public class OptionalReflection {
    static class Target {
        private int number = 41;
        int add(int a, int b) {
            return a + b + number;
        }
        Target() {}
        Target(int n) { number = n; }
        static String named(String name, int count) {
            return name + ":" + count;
        }
    }

    interface Named {
        default String greet(String who) {
            return "hi " + who;
        }
    }

    static class Greeter implements Named {}

    public static void main(String[] args) throws Throwable {
        Optional<String> text = Optional.of("abc");
        Optional<String> empty = Optional.empty();
        System.out.println(text.map(String::toUpperCase).orElse("none") + " " + empty.orElse("fallback") + " "
                + Optional.ofNullable(null).isPresent() + " " + text.filter(s -> s.length() > 2).get() + " "
                + text.flatMap(s -> Optional.of(s.length())).get() + " " + text.or(() -> Optional.of("x")).get() + " "
                + text.orElseGet(() -> "x") + " " + empty.isPresent() + " " + text.isPresent() + " " + text.isEmpty()
                + " " + text.toString() + " " + empty.toString() + " " + text.equals(Optional.of("abc")) + " "
                + text.hashCode());
        try {
            empty.orElseThrow(() -> new IllegalStateException("empty"));
        } catch (IllegalStateException e) {
            System.out.println("orElseThrow:" + e.getMessage());
        }
        OptionalInt one = OptionalInt.of(7);
        OptionalInt noInt = OptionalInt.empty();
        System.out.println(one.getAsInt() + " " + one.isPresent() + " " + noInt.isEmpty() + " " + noInt.orElse(3) + " "
                + noInt.orElseGet(() -> 4) + " " + one.toString() + " " + noInt.toString() + " "
                + one.equals(OptionalInt.of(7)) + " " + one.hashCode() + " "
                + IntStream.of(1, 2, 3).boxed().reduce(OptionalInt.empty(), (o, v) -> OptionalInt.of(o.orElse(0) + v), (a, b) -> a).getAsInt());
        OptionalLong longValue = OptionalLong.of(9_000_000_000L);
        OptionalLong noLong = OptionalLong.empty();
        System.out.println(longValue.getAsLong() + " " + longValue.isPresent() + " " + noLong.isEmpty() + " "
                + noLong.orElse(5L) + " " + noLong.orElseGet(() -> 6L) + " " + longValue.toString() + " "
                + noLong.toString() + " " + longValue.equals(OptionalLong.of(9_000_000_000L)) + " " + longValue.hashCode());
        OptionalDouble ratio = OptionalDouble.of(1.5);
        OptionalDouble noRatio = OptionalDouble.empty();
        System.out.println(ratio.getAsDouble() + " " + ratio.isPresent() + " " + noRatio.isEmpty() + " "
                + noRatio.orElse(2.5) + " " + noRatio.orElseGet(() -> 3.5) + " " + ratio.toString() + " "
                + noRatio.toString() + " " + ratio.equals(OptionalDouble.of(1.5)) + " " + ratio.hashCode());
        List<String> streams = List.of(Optional.of("a"), Optional.of("b"), Optional.<String>empty()).stream()
                .flatMap(Optional::stream).collect(Collectors.toList());
        System.out.println(streams);
        Optional.of("present").ifPresent(s -> System.out.println("present:" + s));
        Optional.<String>empty().ifPresentOrElse(s -> System.out.println("bad"), () -> System.out.println("absent"));
        Optional.of("x").ifPresentOrElse(s -> System.out.println("one:" + s), () -> System.out.println("bad"));
        System.out.println(Optional.of(1).orElseThrow(IllegalArgumentException::new));
        try {
            Optional.empty().orElseThrow(IllegalArgumentException::new);
        } catch (IllegalArgumentException e) {
            System.out.println("threw");
        }
        try {
            Optional.of(2).stream().map(x -> x + 1).forEach(System.out::println);
        } catch (RuntimeException e) {
            System.out.println("ex");
        }

        int[] ints = {1, 2, 3};
        long[] longs = {4, 5};
        short[] shorts = {6};
        char[] chars = {'a', 'b'};
        byte[] bytes = {7};
        boolean[] flags = {true, false};
        float[] floats = {1.5f};
        double[] doubles = {2.5};
        String[] strings = {"x", "y"};
        System.out.println(Array.getLength(ints) + " " + Array.getInt(ints, 1) + " " + Array.get(longs, 1) + " "
                + Array.getShort(shorts, 0) + " " + Array.getChar(chars, 1) + " " + Array.getByte(bytes, 0) + " "
                + Array.getBoolean(flags, 0) + " " + Array.getFloat(floats, 0) + " " + Array.getDouble(doubles, 0) + " "
                + Array.get(strings, 0));
        Array.setInt(ints, 0, 9);
        Array.setLong(longs, 0, 8L);
        Array.setShort(shorts, 0, (short) 7);
        Array.setChar(chars, 0, 'z');
        Array.setByte(bytes, 0, (byte) 6);
        Array.setBoolean(flags, 1, true);
        Array.setFloat(floats, 0, 3.5f);
        Array.setDouble(doubles, 0, 4.5);
        Array.set(strings, 1, "w");
        System.out.println(ints[0] + " " + longs[0] + " " + shorts[0] + " " + chars[0] + " " + bytes[0] + " "
                + flags[1] + " " + floats[0] + " " + doubles[0] + " " + strings[1]);
        System.out.println(Array.newInstance(int.class, 2).getClass() + " "
                + Array.newInstance(String.class, 0).getClass() + " "
                + Array.newInstance(int.class, new int[] {2, 3}).getClass() + " "
                + Array.newInstance(int[].class, 2).getClass());

        Target target = new Target();
        Method add = Target.class.getDeclaredMethod("add", int.class, int.class);
        Method named = Target.class.getDeclaredMethod("named", String.class, int.class);
        Constructor<Target> constructor = Target.class.getDeclaredConstructor(int.class);
        Field number = Target.class.getDeclaredField("number");
        System.out.println(add.invoke(target, 2, 3) + " "
                + named.invoke(null, "n", 4) + " " + constructor.newInstance(10).number + " " + number.get(target) + " "
                + Modifier.toString(add.getModifiers()) + " " + add.getParameterCount() + " "
                + add.getParameterTypes()[0].getName() + " " + add.getReturnType().getName() + " "
                + add.getDeclaringClass().getName());
        Parameter[] parameters = add.getParameters();
        System.out.println(parameters.length + " " + parameters[0].getType().getName() + " " + named.getParameters()[1].getName());
        System.out.println(Target.class.getDeclaredConstructor().newInstance().number);

        java.lang.invoke.MethodHandles.Lookup lookup = java.lang.invoke.MethodHandles.lookup();
        java.lang.invoke.MethodHandle bound = lookup.findVirtual(Target.class, "add",
                java.lang.invoke.MethodType.methodType(int.class, int.class, int.class)).bindTo(target);
        System.out.println(bound.invoke(1, 2) + " " + bound.type() + " "
                + lookup.findStatic(Target.class, "named",
                        java.lang.invoke.MethodType.methodType(String.class, String.class, int.class)).invoke("k", 5));
        System.out.println(Named.class.getDeclaredMethod("greet", String.class).invoke(new Greeter(), "you"));
        System.out.println(java.lang.invoke.MethodHandles.classData(lookup, "_", Object.class) + " "
                + java.lang.invoke.MethodHandles.classDataAt(lookup, "_", String.class, 0));
        try {
            java.lang.invoke.MethodHandles.classData(lookup, "x", Object.class);
        } catch (IllegalArgumentException e) {
            System.out.println("classData:" + e.getMessage());
        }
        try {
            java.lang.invoke.MethodHandles.classDataAt(lookup, "x", Object.class, 0);
        } catch (IllegalArgumentException e) {
            System.out.println("classDataAt:" + e.getMessage());
        }
        System.out.println(java.lang.invoke.MethodHandles.Lookup.class.getSimpleName() + " "
                + lookup.lookupClass().getSimpleName() + " " + lookup.lookupModes() + " " + lookup.dropLookupMode(java.lang.invoke.MethodHandles.Lookup.PRIVATE));
        AtomicInteger counter = new AtomicInteger(1);
        System.out.println(counter.incrementAndGet() + " " + counter.getAndAdd(4) + " " + counter.get());
    }
}
