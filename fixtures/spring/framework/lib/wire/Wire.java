package wire;

import java.lang.annotation.Retention;
import java.lang.annotation.RetentionPolicy;
import java.lang.reflect.Constructor;
import java.lang.reflect.Field;
import java.lang.reflect.Method;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.Comparator;
import java.util.List;

/** A framework in a jar of its own, which only knows the program by reflection. */
public class Wire {
    @Retention(RetentionPolicy.RUNTIME)
    public @interface Made {}

    @Retention(RetentionPolicy.RUNTIME)
    public @interface Wired {}

    public interface Step {
        void before(Object bean);
    }

    /** Named by a class literal only. */
    static class Announce implements Step {
        private final String prefix;

        Announce() {
            this("bean ");
        }

        Announce(String prefix) {
            this.prefix = prefix;
        }

        @Override
        public void before(Object bean) {
            System.out.println(prefix + bean.getClass().getSimpleName());
        }
    }

    private final List<Object> beans = new ArrayList<>();
    private final Step step;

    public Wire(Class<?> configuration) throws Exception {
        step = (Step) make(Announce.class);
        Object factory = make(configuration);
        Method[] methods = configuration.getDeclaredMethods();
        Arrays.sort(methods, Comparator.comparing(Method::getName));
        for (Method method : methods) {
            if (method.isAnnotationPresent(Made.class)) {
                method.setAccessible(true);
                Object[] arguments = new Object[method.getParameterCount()];
                for (int i = 0; i < arguments.length; i++) {
                    arguments[i] = get(method.getParameterTypes()[i]);
                }
                add(method.invoke(factory, arguments));
            }
        }
    }

    static Object make(Class<?> type) throws Exception {
        Constructor<?> constructor = type.getDeclaredConstructor();
        constructor.setAccessible(true);
        return constructor.newInstance();
    }

    private void add(Object bean) throws Exception {
        for (Field field : bean.getClass().getDeclaredFields()) {
            if (field.isAnnotationPresent(Wired.class)) {
                field.setAccessible(true);
                field.set(bean, get(field.getType()));
            }
        }
        step.before(bean);
        beans.add(bean);
    }

    public <T> T get(Class<T> type) {
        for (Object bean : beans) {
            if (type.isInstance(bean)) {
                return type.cast(bean);
            }
        }
        throw new IllegalStateException("no bean " + type.getName());
    }
}
