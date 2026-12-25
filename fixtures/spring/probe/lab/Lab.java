package lab;

import org.aopalliance.intercept.MethodInterceptor;
import org.springframework.aop.framework.Advised;
import org.springframework.aop.framework.autoproxy.DefaultAdvisorAutoProxyCreator;
import org.springframework.aop.support.AopUtils;
import org.springframework.aop.support.DefaultPointcutAdvisor;
import org.springframework.aop.support.NameMatchMethodPointcut;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.beans.factory.annotation.Lookup;
import org.springframework.context.annotation.AnnotationConfigApplicationContext;
import org.springframework.context.annotation.Bean;
import org.springframework.context.annotation.ComponentScan;
import org.springframework.context.annotation.Configuration;
import org.springframework.context.annotation.Lazy;
import org.springframework.context.annotation.Scope;
import org.springframework.context.annotation.ScopedProxyMode;
import org.springframework.stereotype.Component;

/** Aspects, scoped proxies, `@Lazy` and `@Lookup` on classes without an interface. */
public class Lab {
    @Component
    static class Scale {
        private int uses;

        Scale() {
            System.out.println("new scale");
        }

        public double weigh(String what, double grams) {
            uses++;
            if (grams < 0) {
                throw new IllegalArgumentException(what);
            }
            return grams * 2;
        }

        int weighTwice(long a, int b) {
            return (int) weigh("sum", a + b) + uses;
        }

        protected String weighName() {
            return "scale" + uses;
        }

        public String label() {
            return "label" + uses;
        }

        @Override
        public String toString() {
            return "Scale" + uses;
        }
    }

    @Component
    @Scope(value = "prototype", proxyMode = ScopedProxyMode.TARGET_CLASS)
    static class Sample {
        private static int made;
        private final int number = ++made;

        public int number() {
            return number;
        }
    }

    @Component
    @Scope("prototype")
    static class Tube {
        private static int made;
        final int number = ++made;
    }

    @Component
    abstract static class Rack {
        @Lookup
        abstract Tube tube();

        public String weighTubes() {
            return tube().number + "," + tube().number;
        }
    }

    static class Base {
        public String weighBase() {
            return "base";
        }
    }

    static class Derived extends Base {
        private final String name;

        Derived(String name) {
            this.name = name;
        }

        public String weighDerived(int... parts) {
            return name + parts.length;
        }
    }

    @Component
    static class First {
        final Second second;

        First(@Lazy Second second) {
            this.second = second;
            System.out.println("first");
        }

        String name() {
            return "first of " + second.name();
        }
    }

    @Component
    static class Second {
        @Autowired
        First first;

        Second() {
            System.out.println("second");
        }

        String name() {
            return "second";
        }
    }

    @Component
    static class Desk {
        @Autowired
        Scale scale;
        @Autowired
        Sample sample;
        @Autowired
        Rack rack;
    }

    /** Without `@Bean` methods, Spring 7 puts the aspect on this class and not on a subclass that it made before. */
    @Configuration
    static class Labels {
        public String weighLabels() {
            return "labels";
        }
    }

    @Configuration
    @ComponentScan
    static class Config {
        @Bean
        static DefaultAdvisorAutoProxyCreator creator() {
            return new DefaultAdvisorAutoProxyCreator();
        }

        @Bean
        DefaultPointcutAdvisor advisor() {
            NameMatchMethodPointcut cut = new NameMatchMethodPointcut();
            cut.setMappedName("weigh*");
            return new DefaultPointcutAdvisor(cut, (MethodInterceptor) call -> {
                System.out.println("before " + call.getMethod().getName() + " " + call.getArguments().length);
                Object result = call.proceed();
                System.out.println("after " + result);
                return result instanceof String ? result + "!" : result;
            });
        }

        @Bean
        Base made() {
            return new Derived("derived");
        }
    }

    public static void main(String[] args) {
        try (var context = new AnnotationConfigApplicationContext(Config.class)) {
            Desk desk = context.getBean(Desk.class);
            System.out.println(desk.scale.weigh("salt", 1.5) + " " + desk.scale.label());
            System.out.println(desk.scale.weighTwice(4, 5) + " " + desk.scale.weighName() + " " + desk.scale);
            try {
                desk.scale.weigh("air", -1);
            } catch (IllegalArgumentException e) {
                System.out.println("caught " + e.getMessage());
            }
            System.out.println(AopUtils.isCglibProxy(desk.scale) + " " + (desk.scale instanceof Advised) + " "
                + AopUtils.getTargetClass(desk.scale).getName() + " " + desk.scale.getClass().getSuperclass().getName());
            System.out.println(desk.scale.getClass().getName() + " " + desk.scale.equals(context.getBean(Scale.class))
                + " " + (desk.scale.hashCode() == context.getBean(Scale.class).hashCode()));
            System.out.println(desk.sample.number() + " " + desk.sample.number() + " " + AopUtils.isAopProxy(desk.sample));
            System.out.println(desk.rack.weighTubes() + " " + desk.rack.tube().number);
            Derived derived = (Derived) context.getBean(Base.class);
            System.out.println(derived.weighDerived(1, 2) + " " + derived.weighBase());
            First first = context.getBean(First.class);
            System.out.println(first.name() + " " + (first.second.first == null) + " " + AopUtils.isAopProxy(first.second));
            System.out.println(context.getBean(Config.class).getClass().getName());
            Labels labels = context.getBean(Labels.class);
            System.out.println(labels.weighLabels() + " " + labels.getClass().getSuperclass().getName());
        }
    }
}
