import org.springframework.context.annotation.AnnotationConfigApplicationContext;
import org.springframework.context.annotation.Bean;
import org.springframework.context.annotation.Configuration;

public class DiProbe {
    interface Greeter { String greet(String name); }

    static class PoliteGreeter implements Greeter {
        public String greet(String name) { return "Good day, " + name; }
    }

    static class Welcome {
        private final Greeter greeter;
        Welcome(Greeter greeter) { this.greeter = greeter; }
        void run() { System.out.println(greeter.greet("Spring")); }
    }

    @Configuration(proxyBeanMethods = false)
    static class AppConfig {
        @Bean Greeter greeter() { return new PoliteGreeter(); }
        @Bean Welcome welcome(Greeter greeter) { return new Welcome(greeter); }
    }

    public static void main(String[] args) {
        AnnotationConfigApplicationContext context =
            new AnnotationConfigApplicationContext(AppConfig.class);
        context.getBean(Welcome.class).run();
        context.close();
    }
}
