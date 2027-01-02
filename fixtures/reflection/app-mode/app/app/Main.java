package app;

import dep.ByLiteral;
import dep.Child;
import dep.Dto;
import dep.Mark;
import dep.Meta;
import dep.Passed;
import dep.Things;
import java.lang.reflect.Constructor;
import java.lang.reflect.Field;

/** Annotations and members of classes that nothing else reflects on, and a class that nothing mentions. */
public class Main {
    static String mark(Mark mark) {
        return mark == null ? "none" : mark.value();
    }

    public static void main(String[] args) throws Exception {
        System.out.println("app literal " + mark(AppByLiteral.class.getAnnotation(Mark.class)));
        System.out.println("app instance " + mark(AppByInstance.make().getClass().getAnnotation(Mark.class)));
        System.out.println("literal " + mark(ByLiteral.class.getAnnotation(Mark.class)));
        Class<?> type = Things.byInstance().getClass();
        System.out.println("instance " + mark(type.getAnnotation(Mark.class)) + " " + type.getAnnotations().length
                + " " + type.isAnnotationPresent(Mark.class));
        System.out.println("field " + mark(type.getDeclaredField("size").getAnnotation(Mark.class)));
        var method = type.getDeclaredMethod("name", int.class);
        System.out.println("method " + mark(method.getAnnotation(Mark.class)));
        System.out.println("parameter " + mark((Mark) method.getParameterAnnotations()[0][0]));
        Class<?> child = Things.child().getClass();
        System.out.println("inherited " + child.getAnnotation(Passed.class).value() + " "
                + mark(child.getAnnotation(Mark.class)) + " " + child.getDeclaredAnnotations().length);
        System.out.println("parent " + mark(Child.class.getSuperclass().getAnnotation(Mark.class)));
        System.out.println("meta " + Mark.class.getAnnotation(Meta.class).value());

        Constructor<Dto> constructor = Dto.class.getDeclaredConstructor();
        Dto dto = constructor.newInstance();
        for (String name : new String[] {"title", "count"}) {
            Field field = Dto.class.getDeclaredField(name);
            field.setAccessible(true);
            field.set(dto, name.equals("title") ? "mapped" : 2);
        }
        System.out.println("dto " + dto + " " + Dto.class.getDeclaredFields().length);

        // A class of the application that only this computed name reaches.
        String name = "app.Unre" + (args.length == 0 ? "ferenced" : args[0]);
        Object unreferenced = Class.forName(name).getDeclaredConstructor().newInstance();
        System.out.println("unreferenced " + unreferenced + " " + mark(unreferenced.getClass().getAnnotation(Mark.class)));
    }
}
