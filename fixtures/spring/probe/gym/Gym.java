package gym;

import org.aopalliance.intercept.MethodInterceptor;
import org.springframework.aop.framework.Advised;
import org.springframework.aop.framework.ProxyFactory;
import org.springframework.aop.framework.autoproxy.DefaultAdvisorAutoProxyCreator;
import org.springframework.aop.support.AopUtils;
import org.springframework.aop.support.DefaultPointcutAdvisor;
import org.springframework.aop.support.NameMatchMethodPointcut;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.beans.factory.annotation.Lookup;
import org.springframework.context.annotation.*;
import org.springframework.core.annotation.Order;
import org.springframework.stereotype.Component;

public class Gym {
    interface Coach { String train(String who); default String rest() { return "rest"; } }
    interface Clock { int tick(); }

    @Component static class Strict implements Coach {
        public String train(String who) { if (who.isEmpty()) throw new IllegalArgumentException("who?"); return "train " + who; }
    }
    @Component @Scope(value = "prototype", proxyMode = ScopedProxyMode.INTERFACES) static class Ticker implements Clock {
        static int made; final int id = ++made;
        public int tick() { return id; }
    }
    @Component static class First { final Coach coach; First(@Lazy Coach coach) { this.coach = coach; System.out.println("first"); } }
    @Component static class Hall { @Autowired Clock clock; @Autowired Coach coach; }

    @Configuration(proxyBeanMethods = false) @ComponentScan
    static class Config {
        @Bean static DefaultAdvisorAutoProxyCreator creator() { return new DefaultAdvisorAutoProxyCreator(); }
        @Bean DefaultPointcutAdvisor advisor() {
            NameMatchMethodPointcut cut = new NameMatchMethodPointcut(); cut.setMappedName("tr*");
            return new DefaultPointcutAdvisor(cut, (MethodInterceptor) call -> { System.out.println("before " + call.getMethod().getName()); Object result = call.proceed(); System.out.println("after " + result); return result + "!"; });
        }
    }

    public static void main(String[] args) {
        try (var context = new AnnotationConfigApplicationContext(Config.class)) {
            Hall hall = context.getBean(Hall.class);
            System.out.println(hall.coach.train("ann") + " " + hall.coach.rest());
            System.out.println(hall.clock.tick() + " " + hall.clock.tick());
            System.out.println(AopUtils.isJdkDynamicProxy(hall.coach) + " " + (hall.coach instanceof Advised) + " " + AopUtils.getTargetClass(hall.coach).getName());
            System.out.println(context.getBean(First.class).coach.train("bob"));
            try { hall.coach.train(""); } catch (IllegalArgumentException e) { System.out.println(e.getMessage()); }
        }
        ProxyFactory factory = new ProxyFactory(new Strict());
        factory.addAdvice((MethodInterceptor) call -> call.getArguments().length + ":" + call.proceed());
        Coach coach = (Coach) factory.getProxy();
        System.out.println(coach.train("cy") + " " + coach.rest() + " " + coach.equals(coach));
    }
}
