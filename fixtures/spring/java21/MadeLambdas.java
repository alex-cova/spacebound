import java.io.Serializable;
import java.lang.invoke.CallSite;
import java.lang.invoke.ConstantCallSite;
import java.lang.invoke.LambdaConversionException;
import java.lang.invoke.LambdaMetafactory;
import java.lang.invoke.MethodHandle;
import java.lang.invoke.MethodHandleProxies;
import java.lang.invoke.MethodHandles;
import java.lang.invoke.MethodType;
import java.lang.invoke.MutableCallSite;
import java.lang.invoke.VolatileCallSite;
import java.lang.invoke.WrongMethodTypeException;
import java.util.Comparator;
import java.util.List;
import java.util.function.Function;
import java.util.function.IntBinaryOperator;
import java.util.function.Supplier;
import java.util.function.ToIntFunction;

/** Programs that call the factories of lambda expressions and make call sites themselves. */
public class MadeLambdas {
    public static class Person {
        private final String name;
        private final int age;

        Person(String name, int age) {
            this.name = name;
            this.age = age;
        }

        public String getName() {
            return name;
        }

        public int getAge() {
            return age;
        }
    }

    interface Greeting {
        String greet(String name);

        default String twice(String name) {
            return greet(greet(name));
        }
    }

    interface Marker {}

    static String greet(String start, String name) {
        return start + " " + name;
    }

    static int add(int a, int b) {
        return a + b;
    }

    public static void main(String[] args) throws Throwable {
        var lookup = MethodHandles.lookup();
        var people = List.of(new Person("Ann", 41), new Person("Bob", 7));

        MethodHandle getName = lookup.findVirtual(Person.class, "getName", MethodType.methodType(String.class));
        CallSite site = LambdaMetafactory.metafactory(lookup, "apply", MethodType.methodType(Function.class),
                MethodType.methodType(Object.class, Object.class), getName, MethodType.methodType(String.class, Person.class));
        System.out.println(site.getClass().getSimpleName() + " " + site.type());
        @SuppressWarnings("unchecked")
        var name = (Function<Object, Object>) site.getTarget().invokeExact();
        System.out.println(name.apply(people.get(0)) + " " + name.andThen(String::valueOf).apply(people.get(1)));
        System.out.println(site.getTarget().invoke() == (Object) name);
        try {
            name.apply("text");
        } catch (ClassCastException e) {
            System.out.println("ClassCastException");
        }

        MethodHandle getAge = lookup.findVirtual(Person.class, "getAge", MethodType.methodType(int.class));
        @SuppressWarnings("unchecked")
        var age = (ToIntFunction<Person>) LambdaMetafactory.metafactory(lookup, "applyAsInt", MethodType.methodType(ToIntFunction.class),
                MethodType.methodType(int.class, Object.class), getAge, MethodType.methodType(int.class, Person.class)).getTarget().invoke();
        System.out.println(people.stream().sorted(Comparator.comparingInt(age)).map(name).toList());

        MethodHandle greet = lookup.findStatic(MadeLambdas.class, "greet", MethodType.methodType(String.class, String.class, String.class));
        MethodHandle make = LambdaMetafactory.metafactory(lookup, "greet", MethodType.methodType(Greeting.class, String.class),
                MethodType.methodType(String.class, String.class), greet, MethodType.methodType(String.class, String.class)).getTarget();
        var hello = (Greeting) make.invokeExact("Hello");
        var bye = (Greeting) make.invokeExact("Bye");
        System.out.println(hello.greet("Ann") + ", " + bye.greet("Bob") + ", " + hello.twice("Cy") + " " + hello.equals(bye) + " "
                + hello.equals(hello) + " " + (hello.hashCode() == hello.hashCode()));

        MethodHandle add = lookup.findStatic(MadeLambdas.class, "add", MethodType.methodType(int.class, int.class, int.class));
        MethodType ints = MethodType.methodType(int.class, int.class, int.class);
        var sum = (IntBinaryOperator) LambdaMetafactory.altMetafactory(lookup, "applyAsInt", MethodType.methodType(IntBinaryOperator.class),
                ints, add, ints, LambdaMetafactory.FLAG_MARKERS | LambdaMetafactory.FLAG_SERIALIZABLE, 1, Marker.class).getTarget().invoke();
        System.out.println(sum.applyAsInt(40, 2) + " " + (sum instanceof Marker) + " " + (sum instanceof Serializable));

        try {
            LambdaMetafactory.metafactory(lookup, "charAt", MethodType.methodType(String.class),
                    MethodType.methodType(Object.class, Object.class), getName, MethodType.methodType(String.class, Person.class));
        } catch (LambdaConversionException e) {
            System.out.println(e.getMessage());
        }
        try {
            LambdaMetafactory.metafactory(lookup, "get", MethodType.methodType(Supplier.class),
                    MethodType.methodType(Object.class), getName, MethodType.methodType(String.class));
        } catch (LambdaConversionException e) {
            System.out.println("LambdaConversionException");
        }

        var proxied = MethodHandleProxies.asInterfaceInstance(IntBinaryOperator.class, add);
        System.out.println(proxied.applyAsInt(1, 2) + " " + MethodHandleProxies.isWrapperInstance(proxied) + " "
                + MethodHandleProxies.isWrapperInstance(sum) + " " + (MethodHandleProxies.wrapperInstanceTarget(proxied) == add) + " "
                + MethodHandleProxies.wrapperInstanceType(proxied));
        try {
            MethodHandleProxies.asInterfaceInstance(List.class, add);
        } catch (IllegalArgumentException e) {
            System.out.println(e.getMessage());
        }

        var changing = new MutableCallSite(ints);
        MethodHandle invoker = changing.dynamicInvoker();
        try {
            System.out.println((int) invoker.invokeExact(1, 2));
        } catch (IllegalStateException e) {
            System.out.println(e.getMessage());
        }
        changing.setTarget(add);
        System.out.println((int) invoker.invokeExact(1, 2));
        changing.setTarget(lookup.findStatic(Math.class, "max", ints));
        MutableCallSite.syncAll(new MutableCallSite[] {changing});
        System.out.println((int) invoker.invokeExact(1, 2));
        try {
            changing.setTarget(getName);
        } catch (WrongMethodTypeException e) {
            System.out.println("WrongMethodTypeException");
        }
        var shared = new VolatileCallSite(add);
        shared.setTarget(lookup.findStatic(Math.class, "min", ints));
        System.out.println((int) shared.dynamicInvoker().invokeExact(1, 2));
        try {
            new ConstantCallSite(add).setTarget(add);
        } catch (UnsupportedOperationException e) {
            System.out.println("UnsupportedOperationException");
        }
    }
}
