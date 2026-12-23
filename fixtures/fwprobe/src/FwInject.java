import java.lang.reflect.Constructor;
import java.lang.reflect.Field;
import java.lang.reflect.Method;

/** DI-style container: construct, inject private field, call init, read config. */
public class FwInject {
    public static class Config {
        public String greeting = "hello";
    }

    public static class Service {
        private Config config;
        private boolean ready;

        public Service() {}

        private void init() {
            ready = config != null;
        }

        public String serve(String name) {
            return (ready ? config.greeting : "unready") + " " + name;
        }
    }

    static void show(String tag, Object v) {
        System.out.println(tag + "=" + v);
    }

    public static void main(String[] args) throws Exception {
        Class<?> svcClass = Class.forName("FwInject$Service");
        Constructor<?> ctor = svcClass.getDeclaredConstructor();
        Object svc = ctor.newInstance();
        show("constructed", svcClass.getName());

        Class<?> cfgClass = Class.forName("FwInject$Config");
        Object cfg = cfgClass.getDeclaredConstructor().newInstance();
        Field greeting = cfgClass.getDeclaredField("greeting");
        greeting.set(cfg, "hi");

        Field dep = svcClass.getDeclaredField("config");
        dep.setAccessible(true);
        dep.set(svc, cfg);

        Method init = svcClass.getDeclaredMethod("init");
        init.setAccessible(true);
        init.invoke(svc);

        Method serve = svcClass.getMethod("serve", String.class);
        show("serve", serve.invoke(svc, "bob"));
        show("greeting", greeting.get(cfg));
    }
}
