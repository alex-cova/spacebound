package bakery;

import java.lang.annotation.Retention;
import java.lang.annotation.RetentionPolicy;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.context.annotation.AnnotationConfigApplicationContext;
import org.springframework.context.annotation.Bean;
import org.springframework.context.annotation.Configuration;
import org.springframework.context.annotation.Import;
import org.springframework.context.annotation.Scope;

/** Plain configuration classes, whose methods call each other and get the beans. */
public class Bakery {
    static class Oven {
        static int made;
        final int number = ++made;
    }

    record Bread(Oven oven, String flour) {}

    record Order(int number) {}

    @Configuration
    @Retention(RetentionPolicy.RUNTIME)
    @interface Kitchen {}

    @Configuration
    static class Ovens {
        @Bean
        Oven oven() {
            return new Oven();
        }

        @Bean
        Bread white() {
            return new Bread(oven(), "white");
        }

        @Bean
        Bread rye() {
            return new Bread(oven(), "rye");
        }

        @Bean
        @Scope("prototype")
        Order order() {
            return new Order(oven().number * 10 + ++orders);
        }

        private int orders;
    }

    @Kitchen
    @Import(Ovens.class)
    static class Shop {
        private final Ovens ovens;
        @Autowired Bread rye;

        Shop(Ovens ovens) {
            this.ovens = ovens;
        }

        @Bean
        String sign() {
            return rye.flour() + " " + (rye.oven() == ovens.oven()) + " " + ovens.white().oven().number;
        }

        @Bean
        Runnable broken() {
            return () -> {
                throw new IllegalStateException("burnt");
            };
        }
    }

    public static void main(String[] args) {
        try (var context = new AnnotationConfigApplicationContext(Shop.class)) {
            System.out.println(context.getBean("white", Bread.class).oven() == context.getBean(Oven.class));
            System.out.println(context.getBean("sign") + " " + Oven.made);
            System.out.println(context.getBean(Order.class) + " " + context.getBean(Order.class));
            System.out.println(context.getBean(Ovens.class).order().number());
            System.out.println(context.getBean(Shop.class).getClass().getName());
            System.out.println(context.getBean(Shop.class) instanceof Shop);
            try {
                context.getBean(Runnable.class).run();
            } catch (IllegalStateException e) {
                System.out.println(e.getMessage());
            }
        }
    }
}
