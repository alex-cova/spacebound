package feature;

import java.util.function.BiFunction;
import java.util.function.Consumer;
import java.util.function.Function;
import java.util.function.Predicate;
import java.util.function.Supplier;

/** Lambdas, method references, captures, and throwing closures. */
@FunctionalInterface
interface NamedFn {
    String apply(String s);
}

final class FunctionalSuite {
  static void run() {
    Function<String, String> ref = FunctionalSuite::tag;
    System.out.println("fn:ref " + ref.apply("a"));
    System.out.println("fn:lam " + ((Function<String, String>) s -> s + "?").apply("b"));
    String cap = "c";
    System.out.println("fn:cap " + ((Function<String, String>) s -> s + cap).apply("x"));
    System.out.println("fn:pred " + ((Predicate<String>) s -> s.length() == 1).test("z"));
    StringBuilder buf = new StringBuilder("p");
    Consumer<StringBuilder> add = b -> b.append('q');
    add.accept(buf);
    System.out.println("fn:cons " + buf);
    System.out.println("fn:sup " + ((Supplier<String>) () -> "s").get());
    System.out.println("fn:bin " + ((BiFunction<String, String, String>) (a, b) -> a + b).apply("m", "n"));
    NamedFn iface = FunctionalSuite::tag;
    System.out.println("fn:iface " + iface.apply("i"));
    try {
      Function<String, String> boom = s -> {
        throw new IllegalStateException("fn");
      };
      boom.apply("z");
    } catch (IllegalStateException e) {
      System.out.println("fn:throw " + e.getMessage());
    }
  }

  static String tag(String s) {
    return s + "!";
  }
}