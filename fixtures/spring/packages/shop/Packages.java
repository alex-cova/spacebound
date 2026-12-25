package shop;

import java.lang.annotation.Annotation;
import java.lang.reflect.AnnotatedElement;
import java.util.Iterator;
import java.util.ServiceLoader;
import plain.Item;

/** Packages with and without annotations, and services that nothing provides. */
public class Packages {
    interface Service {}

    static void show(Class<?> type) {
        Package owner = type.getPackage();
        if (owner == null) {
            System.out.println(type.getName() + " has no package");
            return;
        }
        AnnotatedElement element = owner;
        System.out.println(owner.getName() + ", " + owner + ", " + owner.isAnnotationPresent(Checked.class) + " "
            + element.getAnnotations().length + " " + (owner.hashCode() == owner.getName().hashCode()));
        for (Annotation annotation : owner.getAnnotations()) {
            System.out.println(annotation.annotationType().getName() + " " + owner.getAnnotation(Checked.class).value());
        }
    }

    public static void main(String[] args) {
        show(Packages.class);
        show(Item.class);
        show(String.class);
        show(int.class);
        show(String[].class);
        System.out.println(Packages.class.getPackage() == Checked.class.getPackage());
        Iterator<Service> services = ServiceLoader.load(Service.class).iterator();
        System.out.println(services.hasNext());
        for (Service service : ServiceLoader.load(Service.class, Packages.class.getClassLoader())) {
            System.out.println(service);
        }
    }
}
