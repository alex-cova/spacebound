package cafe;

import java.util.Locale;
import java.util.function.Supplier;
import org.springframework.beans.factory.BeanFactory;
import org.springframework.beans.factory.FactoryBean;
import org.springframework.beans.factory.NoSuchBeanDefinitionException;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.beans.factory.config.BeanPostProcessor;
import org.springframework.context.annotation.AnnotationConfigApplicationContext;
import org.springframework.context.annotation.Bean;
import org.springframework.context.annotation.Configuration;
import org.springframework.context.annotation.Import;
import org.springframework.context.annotation.PropertySource;
import org.springframework.context.event.ContextRefreshedEvent;
import org.springframework.context.event.EventListener;
import org.springframework.context.support.StaticMessageSource;
import org.springframework.core.env.Environment;
import org.springframework.core.io.Resource;

/** Imports, properties, generic injection, listener methods, factories, messages and failures. */
public class Cafe {
    interface Store<T> {
        T get();
    }

    static class Words implements Store<String> {
        public String get() {
            return "words";
        }
    }

    static class Numbers implements Store<Integer> {
        public Integer get() {
            return 7;
        }
    }

    record Order(String name, int count) {}

    static class Waiter {
        @Autowired Store<String> words;
        @Autowired Store<Integer> numbers;

        @Autowired(required = false)
        Runnable nothing;

        @Autowired Environment environment;

        @Value("${cafe.name}")
        String name;

        @Value("${cafe.tables}")
        int[] tables;

        @Value("classpath:cafe/cafe.properties")
        Resource file;

        @Value("#{order.name() + ' x' + (order.count > 2 ? 'many' : 'few')}")
        String line;

        @Autowired
        void setFactory(BeanFactory factory) {
            System.out.println("setter " + factory.containsBean("order"));
        }

        @EventListener
        void started(ContextRefreshedEvent event) {
            System.out.println("refreshed");
        }

        @EventListener(condition = "#p0.count > 1")
        String ordered(Order order) {
            System.out.println("ordered " + order);
            return "next " + order.name();
        }

        @EventListener
        void text(String text) {
            System.out.println("text " + text);
        }
    }

    static class Clock implements FactoryBean<Supplier<String>> {
        public Supplier<String> getObject() {
            return () -> "tick";
        }

        public Class<?> getObjectType() {
            return Supplier.class;
        }
    }

    static class StoreLog implements BeanPostProcessor {
        public Object postProcessAfterInitialization(Object bean, String name) {
            if (bean instanceof Store) {
                System.out.println("made " + name);
            }
            return bean;
        }
    }

    @Configuration(proxyBeanMethods = false)
    static class Stores {
        @Bean
        Words words() {
            return new Words();
        }

        @Bean
        Numbers numbers() {
            return new Numbers();
        }
    }

    @Configuration(proxyBeanMethods = false)
    @Import(Stores.class)
    @PropertySource("classpath:cafe/cafe.properties")
    static class Config {
        @Bean
        static StoreLog storeLog() {
            return new StoreLog();
        }

        @Bean
        Order order(@Value("${cafe.count:3}") int count) {
            return new Order("tea", count);
        }

        @Bean
        Waiter waiter() {
            return new Waiter();
        }

        @Bean
        Clock clock() {
            return new Clock();
        }

        @Bean
        StaticMessageSource messageSource() {
            StaticMessageSource source = new StaticMessageSource();
            source.addMessage("hello", Locale.US, "Hello {0}, {1} left");
            return source;
        }
    }

    static class Incomplete {
        Incomplete(Runnable missing) {}
    }

    public static void main(String[] args) {
        AnnotationConfigApplicationContext context = new AnnotationConfigApplicationContext();
        context.getEnvironment().setActiveProfiles("live");
        context.register(Config.class);
        context.refresh();

        Waiter waiter = context.getBean(Waiter.class);
        System.out.println(waiter.words.get() + " " + waiter.numbers.get() + " " + waiter.nothing);
        System.out.println(waiter.name + " " + waiter.tables.length + " " + waiter.file.exists() + " " + waiter.line);
        System.out.println(
                waiter.environment.getProperty("cafe.count", Integer.class)
                        + " "
                        + waiter.environment.matchesProfiles("live"));
        System.out.println(
                ((Supplier<?>) context.getBean("clock")).get()
                        + " "
                        + context.getBean("&clock").getClass().getSimpleName());
        System.out.println(context.getMessage("hello", new Object[] {"you", 1234}, Locale.US));
        context.publishEvent(new Order("jam", 2));
        context.registerBean("late", Order.class, () -> new Order("late", 1));
        System.out.println(context.getBean("late"));
        try {
            context.getBean(Runnable.class);
        } catch (NoSuchBeanDefinitionException e) {
            System.out.println(e.getMessage());
        }
        context.close();

        try (var broken = new AnnotationConfigApplicationContext(Incomplete.class)) {
            System.out.println("not reached");
        } catch (Exception e) {
            System.out.println(e.getMessage());
        }
    }
}
