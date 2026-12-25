package studio;

import java.lang.annotation.Retention;
import java.lang.annotation.RetentionPolicy;
import org.aspectj.lang.JoinPoint;
import org.aspectj.lang.ProceedingJoinPoint;
import org.aspectj.lang.annotation.After;
import org.aspectj.lang.annotation.AfterReturning;
import org.aspectj.lang.annotation.AfterThrowing;
import org.aspectj.lang.annotation.Around;
import org.aspectj.lang.annotation.Aspect;
import org.aspectj.lang.annotation.Before;
import org.aspectj.lang.annotation.Pointcut;
import org.springframework.context.annotation.AnnotationConfigApplicationContext;
import org.springframework.context.annotation.ComponentScan;
import org.springframework.context.annotation.Configuration;
import org.springframework.context.annotation.EnableAspectJAutoProxy;
import org.springframework.core.annotation.Order;
import org.springframework.stereotype.Component;

/** Aspects written with AspectJ's annotations. */
public class Studio {
    @Retention(RetentionPolicy.RUNTIME)
    @interface Timed {
        String value() default "none";
    }

    interface Printer {
        String print(String text);
    }

    @Component
    static class Camera {
        String shoot(String what, int times) {
            return what + times;
        }

        @Timed("slow")
        public String develop() {
            return "film";
        }

        public void drop() {
            throw new IllegalStateException("broken");
        }
    }

    @Component
    static class Inkjet implements Printer {
        @Override
        public String print(String text) {
            return "ink " + text;
        }
    }

    @Aspect
    @Component
    static class Notes {
        @Pointcut("execution(* studio.Studio.Camera.shoot(..))")
        void shooting() {}

        @Before("shooting() && args(what, times)")
        void before(JoinPoint point, String what, int times) {
            System.out.println("before " + point.getSignature().getName() + " " + what + " " + times);
        }

        @Around("@annotation(timed)")
        Object around(ProceedingJoinPoint point, Timed timed) throws Throwable {
            System.out.println("start " + timed.value());
            Object result = point.proceed();
            System.out.println("end " + result);
            return result + "!";
        }

        @AfterReturning(pointcut = "bean(*nkjet) || within(studio.Studio.Camera) && !shooting()", returning = "result")
        void returned(JoinPoint point, Object result) {
            System.out.println("returned " + point.getSignature().toShortString() + " " + result);
        }

        @AfterThrowing(pointcut = "execution(void drop())", throwing = "error")
        void failed(IllegalStateException error) {
            System.out.println("failed " + error.getMessage());
        }
    }

    /** Pointcuts for other aspects. */
    static class Pointcuts {
        @Pointcut("within(studio.*) && target(studio.Studio.Printer)")
        void printing() {}
    }

    /** Runs outside the advice of `Notes`. */
    @Aspect
    @Component
    @Order(1)
    static class Ledger {
        private int entries;

        @After("studio.Studio.Pointcuts.printing() || execution(* *..Camera.d*())")
        void count(JoinPoint point) {
            entries++;
            System.out.println("entry " + entries + " " + point.getSignature());
        }

        @Around("execution(String print(String)) && args(text) && this(printer)")
        Object louder(ProceedingJoinPoint point, String text, Printer printer) throws Throwable {
            return point.proceed(new Object[] {text.toUpperCase()});
        }
    }

    @Configuration
    @ComponentScan
    @EnableAspectJAutoProxy
    static class Config {}

    public static void main(String[] args) {
        try (var context = new AnnotationConfigApplicationContext(Config.class)) {
            Camera camera = context.getBean(Camera.class);
            System.out.println(camera.shoot("cat", 2));
            System.out.println(camera.develop());
            try {
                camera.drop();
            } catch (IllegalStateException e) {
                System.out.println("caught " + e.getMessage());
            }
            System.out.println(context.getBean(Printer.class).print("page"));
        }
    }
}
