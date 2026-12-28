package app;

import java.lang.annotation.Retention;
import java.lang.annotation.RetentionPolicy;
import java.util.List;
import java.util.Map;
import org.springframework.context.annotation.ComponentScan;
import org.springframework.web.bind.annotation.*;

@ComponentScan
public class Controllers {
    public static void main(String[] args) {}

    @Retention(RetentionPolicy.RUNTIME)
    @RequestMapping(path = "/echo", method = RequestMethod.POST)
    @interface Echo {}

    interface Endpoint<T> {
        @Echo List<T> echo(@RequestBody Map<String, T> body);
    }

    @RestController
    static class Handler implements Endpoint<Payload> {
        public List<Payload> echo(Map<String, Payload> body) {
            return List.copyOf(body.values());
        }
        public String unused() { return Dependency.unused(); }
    }

    static class Base<T> {
        private T value;
        public T getValue() { return value; }
        public void setValue(T value) { this.value = value; }
    }

    static class Payload extends Base<Nested> {}
    record Nested(String text) {}
    static class Dependency {
        static String unused() { return "unused"; }
    }
}
