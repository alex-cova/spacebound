package shop;

import java.util.List;
import java.util.Map;
import org.springframework.beans.factory.DisposableBean;
import org.springframework.beans.factory.InitializingBean;
import org.springframework.beans.factory.ObjectProvider;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.beans.factory.annotation.Qualifier;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.context.ApplicationEvent;
import org.springframework.context.ApplicationListener;
import org.springframework.context.annotation.*;
import org.springframework.stereotype.Component;
import org.springframework.stereotype.Service;

/** A program with the parts of dependency injection that the probe leaves out. */
public class Shop {
    public interface Discount {
        int of(int price);
    }

    @Component("half")
    public static class Half implements Discount {
        public int of(int price) {
            return price / 2;
        }
    }

    @Component("none")
    @Primary
    public static class None implements Discount {
        public int of(int price) {
            return price;
        }
    }

    @Service
    public static class Prices implements InitializingBean, DisposableBean {
        @Autowired private Discount discount;

        @Autowired
        @Qualifier("half")
        private Discount sale;

        @Autowired private List<Discount> all;
        @Autowired private Map<String, Discount> byName;

        @Value("${shop.base:40}")
        private int base;

        @Value("#{2 * 21}")
        private int answer;

        public void afterPropertiesSet() {
            System.out.println("prices ready");
        }

        public void destroy() {
            System.out.println("prices closed");
        }

        String show() {
            return discount.of(base) + " " + sale.of(base) + " " + all.size() + " " + byName.keySet() + " " + answer;
        }
    }

    @Component
    @Scope("prototype")
    public static class Cart {
        static int made;
        final int id = ++made;
    }

    @Component
    @Lazy
    public static class Slow {
        Slow() {
            System.out.println("slow made");
        }
    }

    @Component
    public static class Till {
        private final Prices prices;
        private final ObjectProvider<Cart> carts;

        public Till(Prices prices, ObjectProvider<Cart> carts) {
            this.prices = prices;
            this.carts = carts;
        }

        void run() {
            System.out.println(prices.show());
            System.out.println(carts.getObject().id + " " + carts.getObject().id);
        }
    }

    public static class Sold extends ApplicationEvent {
        public Sold(Object source) {
            super(source);
        }
    }

    @Component
    public static class Log implements ApplicationListener<Sold> {
        public void onApplicationEvent(Sold sold) {
            System.out.println("sold " + sold.getSource());
        }
    }

    public static class Door {
        public void open() {
            System.out.println("open");
        }

        public void shut() {
            System.out.println("shut");
        }
    }

    @Configuration(proxyBeanMethods = false)
    @ComponentScan(basePackageClasses = Shop.class)
    public static class Config {
        @Bean
        @Profile("test")
        String testOnly() {
            return "test";
        }

        @Bean(initMethod = "open", destroyMethod = "shut")
        Door door() {
            return new Door();
        }
    }

    public static void main(String[] args) {
        try (AnnotationConfigApplicationContext context = new AnnotationConfigApplicationContext(Config.class)) {
            context.getBean(Till.class).run();
            context.getBean(Slow.class);
            context.publishEvent(new Sold("book"));
            System.out.println(
                    context.containsBean("testOnly") + " " + context.getBeansOfType(Discount.class).keySet());
        }
    }
}
