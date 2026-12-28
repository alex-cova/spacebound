import java.util.ArrayList;
import java.util.Arrays;
import java.util.Comparator;
import java.util.List;
import java.util.function.Function;
import java.util.function.Supplier;

/** What the classes of lambdas say about themselves. Frameworks tell them from others by their names. */
public class LambdaClasses {
    interface Own {
        int apply(int x);
    }

    /** Without the number, which differs. */
    private static String number(String text) {
        return text.replaceAll("0x[0-9a-f]{16}", "0x");
    }

    private static void show(Object lambda) {
        Class<?> type = lambda.getClass();
        System.out.println(number(type.getName()) + " " + number(type.getSimpleName()) + " '" + type.getPackageName()
                + "' " + type.getCanonicalName() + " " + number(type.getTypeName()));
        System.out.println(number(type.toString()) + " " + number(type.toGenericString()) + " "
                + number(type.descriptorString()));
        System.out.println(type.isSynthetic() + " " + type.isHidden() + " " + Integer.toHexString(type.getModifiers())
                + " " + type.getSuperclass() + " " + Arrays.toString(type.getInterfaces()));
        System.out.println(type.isAnonymousClass() + " " + type.isLocalClass() + " " + type.isMemberClass() + " "
                + type.getEnclosingClass() + " " + type.getNestHost() + " " + (type.getClassLoader() == null));
        try {
            System.out.println(Class.forName(type.getName()));
        } catch (ClassNotFoundException e) {
            System.out.println("no class of that name");
        }
        System.out.println(lambda.toString().matches(".*0x[0-9a-f]{16}@[0-9a-f]+"));
    }

    public static void main(String[] args) {
        int captured = args.length + 1;
        Own own = x -> x + captured;
        show(own);
        show((Runnable) () -> {});
        show((Function<String, Integer>) String::length);
        show(Comparator.comparing(String::length));
        Supplier<List<String>> maker = ArrayList::new;
        show(maker);
        Own[] both = new Own[2];
        for (int i = 0; i < 2; i++) {
            int added = i;
            both[i] = x -> x + added;
        }
        System.out.println((both[0].getClass() == both[1].getClass()) + " " + (own.getClass() == both[0].getClass()));
        System.out.println(Integer.class.isHidden() + " " + new Object() {}.getClass().isHidden());
        try {
            Object text = maker;
            System.out.println((String) text);
        } catch (ClassCastException e) {
            System.out.println(number(e.getMessage()));
        }
    }
}
