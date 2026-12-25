package depot;

import java.util.ArrayList;
import java.util.Comparator;
import java.util.List;
import java.util.concurrent.Callable;
import java.util.function.Function;
import java.util.function.Supplier;
import org.aspectj.lang.ProceedingJoinPoint;
import org.aspectj.lang.annotation.Around;
import org.aspectj.lang.annotation.Aspect;
import org.aspectj.lang.annotation.Before;
import org.springframework.aop.support.AopUtils;
import org.springframework.beans.factory.annotation.Qualifier;
import org.springframework.context.annotation.AnnotationConfigApplicationContext;
import org.springframework.context.annotation.Bean;
import org.springframework.context.annotation.ComponentScan;
import org.springframework.context.annotation.Configuration;
import org.springframework.context.annotation.EnableAspectJAutoProxy;
import org.springframework.context.annotation.Lazy;
import org.springframework.context.annotation.Scope;
import org.springframework.context.annotation.ScopedProxyMode;
import org.springframework.stereotype.Component;

/** Aspects on beans whose interfaces are the JDK's. */
public class Depot {
    @Component("crates")
    static class Crates implements Supplier<String> {
        @Override
        public String get() {
            return "crate";
        }
    }

    @Component
    static class Labels implements Function<String, String> {
        @Override
        public String apply(String text) {
            if (text.isEmpty()) throw new IllegalArgumentException("no text");
            return "<" + text + ">";
        }
    }

    @Component("shift")
    static class Shift implements Runnable, Callable<Integer> {
        private int runs;

        @Override
        public void run() {
            runs++;
        }

        @Override
        public Integer call() {
            return runs;
        }
    }

    @Component
    static class Longest implements Comparator<String> {
        @Override
        public int compare(String left, String right) {
            return right.length() - left.length();
        }
    }

    @Component("ticket")
    @Scope(value = "prototype", proxyMode = ScopedProxyMode.INTERFACES)
    static class Ticket implements Supplier<Integer> {
        private static int made;
        private final int number = ++made;

        @Override
        public Integer get() {
            return number;
        }
    }

    @Component
    static class Office {
        private final Supplier<String> crates;

        Office(@Lazy @Qualifier("crates") Supplier<String> crates) {
            this.crates = crates;
        }

        String order() {
            return "one " + crates.get();
        }
    }

    @Aspect
    @Component
    static class Clerk {
        @Around("execution(* java.util.function.Supplier.get()) && target(depot.Depot.Crates)")
        Object count(ProceedingJoinPoint call) throws Throwable {
            return call.proceed() + " no. 7";
        }

        @Around("execution(* java.util.function.Function.apply(..)) && args(text)")
        Object trim(ProceedingJoinPoint call, String text) throws Throwable {
            System.out.println("label for '" + text + "'");
            return call.proceed(new Object[] {text.trim()});
        }

        @Before("bean(shift) || bean(night)")
        void clock() {
            System.out.println("clock");
        }

        @Before("bean(shelf) && execution(boolean add(..)) && args(item)")
        void store(Object item) {
            System.out.println("store " + item);
        }

        @Around("execution(int java.util.Comparator.compare(..))")
        Object turn(ProceedingJoinPoint call) throws Throwable {
            return -(Integer) call.proceed();
        }
    }

    @Configuration(proxyBeanMethods = false)
    @ComponentScan
    @EnableAspectJAutoProxy
    static class Config {
        @Bean
        Runnable night() {
            return () -> System.out.println("night");
        }

        @Bean
        List<String> shelf() {
            return new ArrayList<>(List.of("jar"));
        }
    }

    @SuppressWarnings("unchecked")
    public static void main(String[] args) throws Exception {
        try (var context = new AnnotationConfigApplicationContext(Config.class)) {
            var crates = (Supplier<String>) context.getBean("crates");
            System.out.println(crates.get() + " " + AopUtils.isJdkDynamicProxy(crates) + " " + (crates instanceof Function));
            System.out.println(context.getBean(Office.class).order());
            var labels = (Function<String, String>) context.getBean(Function.class);
            System.out.println(labels.apply(" tea "));
            System.out.println(labels.andThen(String::length).apply("milk"));
            System.out.println(List.of("a", "b ").stream().map(labels).toList());
            try {
                labels.apply("  ");
            } catch (IllegalArgumentException e) {
                System.out.println(e.getMessage());
            }
            var shift = context.getBean(Callable.class);
            Thread thread = new Thread((Runnable) shift);
            thread.start();
            thread.join();
            System.out.println(shift.call());
            context.getBean("night", Runnable.class).run();
            System.out.println(List.of("aaa", "b", "cc").stream().sorted(context.getBean(Comparator.class)).toList());
            var shelf = (List<String>) context.getBean("shelf");
            shelf.add("tin");
            for (String item : shelf) System.out.print(item + " ");
            System.out.println(shelf.size() + " " + shelf);
            var ticket = (Supplier<Integer>) context.getBean("ticket");
            System.out.println(ticket.get() + " " + ticket.get());
        }
    }
}
