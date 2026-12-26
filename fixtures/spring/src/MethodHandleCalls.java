import java.lang.invoke.MethodHandle;
import java.lang.invoke.MethodHandles;
import java.lang.invoke.MethodType;
import java.lang.invoke.WrongMethodTypeException;
import java.util.Arrays;
import java.util.List;

/** Method handles that only the running program knows. */
public class MethodHandleCalls {
    public static class Account {
        private final String name;
        public long balance;
        static int made;

        public Account(String name, long balance) {
            this.name = name;
            this.balance = balance;
            made++;
        }

        public String getName() { return name; }
        public long add(long amount) { return balance += amount; }
        public static int twice(int n) { return 2 * n; }
        public static String join(String separator, Object... parts) { return parts.length + separator + Arrays.toString(parts); }
        public void fail(String why) { throw new IllegalStateException(why); }
        private String secret() { return "secret of " + name; }
        boolean isRich(byte limit, char mark, short more, float ratio, double share) { return balance > limit + more && mark == 'x' && ratio < share; }
        @Override public String toString() { return name + ":" + balance; }
    }

    static final MethodHandles.Lookup LOOKUP = MethodHandles.lookup();

    static void members() throws Throwable {
        MethodHandle make = LOOKUP.findConstructor(Account.class, MethodType.methodType(void.class, String.class, long.class));
        Account a = (Account) make.invokeExact("Ada", 10L);
        Object b = make.invoke((Object) "Bob", 5);
        System.out.println(a + " " + b + " " + make.type());
        MethodHandle name = LOOKUP.findVirtual(Account.class, "getName", MethodType.methodType(String.class));
        System.out.println((String) name.invokeExact(a) + " " + name.invoke(b) + " " + name.type());
        MethodHandle add = LOOKUP.unreflect(Account.class.getMethod("add", long.class));
        System.out.println((long) add.invokeExact(a, 7L) + " " + add.invoke(a, 'a') + " " + add.invokeWithArguments(a, 3));
        MethodHandle twice = LOOKUP.findStatic(Account.class, "twice", MethodType.methodType(int.class, int.class));
        System.out.println((int) twice.invokeExact(21) + " " + (long) twice.invoke((short) 4) + " " + (Object) twice.invoke((Integer) 5));
        MethodHandle secret = LOOKUP.findVirtual(Account.class, "secret", MethodType.methodType(String.class));
        System.out.println(secret.invoke(a));
        MethodHandle rich = LOOKUP.findVirtual(Account.class, "isRich",
                MethodType.methodType(boolean.class, byte.class, char.class, short.class, float.class, double.class));
        System.out.println((boolean) rich.invokeExact(a, (byte) 1, 'x', (short) 2, 0.5f, 0.75));
        MethodHandle get = LOOKUP.findGetter(Account.class, "balance", long.class);
        MethodHandle set = LOOKUP.findSetter(Account.class, "balance", long.class);
        set.invokeExact(a, 99L);
        System.out.println((long) get.invokeExact(a) + " " + set.type() + " " + (int) LOOKUP.findStaticGetter(Account.class, "made", int.class).invokeExact());
        MethodHandle join = LOOKUP.findStatic(Account.class, "join", MethodType.methodType(String.class, String.class, Object[].class));
        System.out.println(join.isVarargsCollector() + " " + join.invoke("-", 1, "two", 3.0) + " " + join.invoke("+") + " "
                + join.invokeWithArguments("*", 'c', null) + " " + (String) join.invokeExact("/", new Object[] {1}));
    }

    static void failures() throws Throwable {
        MethodHandle twice = LOOKUP.findStatic(Account.class, "twice", MethodType.methodType(int.class, int.class));
        Account a = new Account("Cy", 1);
        MethodHandle fail = LOOKUP.findVirtual(Account.class, "fail", MethodType.methodType(void.class, String.class));
        Runner[] all = {
            () -> { Object o = twice.invokeExact(1); },
            () -> { long l = (long) twice.invokeExact(1); },
            () -> twice.invoke("x"),
            () -> twice.invoke((Object) "x"),
            () -> twice.invoke((Integer) null),
            () -> twice.invokeWithArguments(1, 2),
            () -> fail.invoke(a, "broken"),
            () -> fail.invoke((Account) null, "x"),
            () -> LOOKUP.findStatic(Account.class, "thrice", MethodType.methodType(int.class, int.class)),
            () -> LOOKUP.findVirtual(Account.class, "getName", MethodType.methodType(int.class)),
            () -> LOOKUP.findConstructor(Account.class, MethodType.methodType(void.class)),
            () -> LOOKUP.findGetter(Account.class, "nothing", int.class),
            () -> ((MethodHandle) null).invoke(),
            () -> twice.asType(MethodType.methodType(int.class, String.class)),
            () -> twice.bindTo("x"),
        };
        for (int i = 0; i < all.length; i++) {
            try {
                all[i].run();
                System.out.println(i + " fine");
            } catch (WrongMethodTypeException | ClassCastException | NullPointerException e) {
                System.out.println(i + " " + e.getClass().getSimpleName());
            } catch (Throwable e) {
                System.out.println(i + " " + e);
            }
        }
    }

    interface Runner { void run() throws Throwable; }

    static int sum(int a, int b, int c) { return 100 * a + 10 * b + c; }
    static String show(Object o) { return "<" + o + ">"; }
    static boolean isSmall(int a) { return a < 10; }
    static int recover(ArithmeticException e, int a, int b) { return -a; }
    static int divide(int a, int b) { return a / b; }
    static int cleanup(Throwable t, int result, int a) { System.out.println("cleanup " + (t == null ? "none" : t.getMessage()) + " " + result + " " + a); return result + 1; }
    static int step(int value, int i, int limit) { return value + i; }

    static MethodHandle own(String name, Class<?> result, Class<?>... types) throws Throwable {
        return LOOKUP.findStatic(MethodHandleCalls.class, name, MethodType.methodType(result, types));
    }

    static void combinations() throws Throwable {
        MethodHandle sum = own("sum", int.class, int.class, int.class, int.class);
        MethodHandle show = own("show", String.class, Object.class);
        System.out.println(MethodHandles.insertArguments(sum, 1, 5).invoke(1, 2) + " "
                + MethodHandles.dropArguments(sum, 1, String.class).invoke(1, "no", 2, 3) + " "
                + MethodHandles.permuteArguments(sum, MethodType.methodType(int.class, int.class, int.class), 1, 0, 1).invoke(3, 4));
        System.out.println(MethodHandles.filterReturnValue(sum.asType(sum.type().changeReturnType(Object.class)), show).invoke(1, 2, 3));
        System.out.println(sum.asSpreader(Object[].class, 2).invoke(7, new Object[] {8, 9}) + " "
                + sum.asSpreader(int[].class, 3).invoke(new int[] {1, 1, 1}) + " " + show.asCollector(Object[].class, 2).type());
        MethodHandle guarded = MethodHandles.guardWithTest(own("isSmall", boolean.class, int.class),
                MethodHandles.dropArguments(MethodHandles.constant(String.class, "small"), 0, int.class),
                MethodHandles.dropArguments(MethodHandles.constant(String.class, "large"), 0, int.class));
        System.out.println(guarded.invoke(3) + " " + guarded.invoke(30));
        MethodHandle divide = own("divide", int.class, int.class, int.class);
        MethodHandle safe = MethodHandles.catchException(divide, ArithmeticException.class,
                own("recover", int.class, ArithmeticException.class, int.class, int.class));
        System.out.println(safe.invoke(8, 2) + " " + safe.invoke(8, 0));
        MethodHandle cleaned = MethodHandles.tryFinally(divide, own("cleanup", int.class, Throwable.class, int.class, int.class));
        System.out.println(cleaned.invoke(9, 3));
        try {
            cleaned.invoke(9, 0);
        } catch (ArithmeticException e) {
            System.out.println(e.getMessage());
        }
        MethodHandle folded = MethodHandles.foldArguments(sum, own("divide", int.class, int.class, int.class));
        System.out.println(folded.invoke(6, 3) + " " + folded.type());
        MethodHandle loop = MethodHandles.countedLoop(MethodHandles.identity(int.class),
                MethodHandles.dropArguments(MethodHandles.constant(int.class, 1000), 0, int.class),
                own("step", int.class, int.class, int.class, int.class));
        System.out.println(loop.invoke(5));
        System.out.println(MethodHandles.explicitCastArguments(sum, MethodType.methodType(byte.class, double.class, Object.class, char.class))
                .invoke(1.9, (Object) 2, 'a') + " " + MethodHandles.zero(double.class).invoke() + " " + MethodHandles.empty(MethodType.methodType(String.class, int.class)).invoke(1));
        MethodHandle put = MethodHandles.arrayElementSetter(String[].class);
        String[] texts = new String[2];
        put.invoke(texts, 1, "b");
        System.out.println(List.of(MethodHandles.arrayElementGetter(String[].class).invoke(texts, 1), MethodHandles.arrayLength(String[].class).invoke(texts)));
        System.out.println(LOOKUP + " " + LOOKUP.in(String.class) + " " + MethodHandles.publicLookup() + " " + LOOKUP.lookupClass());
    }

    static void types() {
        MethodType type = MethodType.methodType(int.class, String.class, long[].class);
        System.out.println(type + " " + type.toMethodDescriptorString() + " " + type.parameterCount() + " " + type.wrap() + " "
                + type.erase() + " " + type.generic() + " " + (type == MethodType.fromMethodDescriptorString("(Ljava/lang/String;[J)I", null)));
        System.out.println(type.insertParameterTypes(1, int.class).changeReturnType(void.class) + " " + type.parameterList() + " " + type.equals(type.dropParameterTypes(0, 1)));
    }

    sealed interface Shape permits Circle, Square {}
    record Circle(int radius) implements Shape {}
    record Square(int side) implements Shape {}

    public static void main(String[] args) throws Throwable {
        members();
        failures();
        combinations();
        types();
        System.out.println(Shape.class.isSealed() + " " + Arrays.toString(Shape.class.getPermittedSubclasses()) + " " + Circle.class.isSealed()
                + " " + Arrays.toString(String.class.getPermittedSubclasses()) + " " + int[].class.describeConstable().get().displayName());
    }
}
