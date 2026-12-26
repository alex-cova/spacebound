import java.beans.IndexedPropertyDescriptor;
import java.beans.IntrospectionException;
import java.beans.PropertyDescriptor;
import java.lang.reflect.Method;

/** Property descriptors built from accessor methods, as Spring builds them. */
public class BeanProperties {
    public static class Person {
        private String name = "none";
        private int age;

        public String getChild(int index) {
            return "child " + index;
        }

        public String getName() { return name; }
        public void setName(String name) { this.name = name; }
        public int getAge() { return age; }
        public void setAge(int age) { this.age = age; }
        public boolean isAdult() { return age >= 18; }
    }

    public static class Employee extends Person {
        public String getTitle() { return "title of " + getName(); }
        public void setTitle(String title) { setName(title); }
        public void setBroken(long value) { }
    }

    /** Overrides what the JDK class computes, like Spring's descriptors. */
    static class Described extends PropertyDescriptor {
        Described(String name, Method read, Method write) throws IntrospectionException {
            super(name, read, write);
        }

        @Override
        public String getDisplayName() { return "<" + getName() + ">"; }
    }

    static void show(PropertyDescriptor property) {
        System.out.println(property.getName() + " " + property.getDisplayName() + " " + property.getPropertyType()
            + " " + (property.getReadMethod() == null ? null : property.getReadMethod().getName())
            + " " + (property.getWriteMethod() == null ? null : property.getWriteMethod().getName())
            + " " + property.isBound() + " " + property.isHidden());
    }

    public static void main(String[] args) throws Exception {
        Method getName = Person.class.getMethod("getName");
        Method setName = Person.class.getMethod("setName", String.class);
        Method getAge = Person.class.getMethod("getAge");
        Method setAge = Person.class.getMethod("setAge", int.class);
        PropertyDescriptor name = new PropertyDescriptor("name", getName, setName);
        PropertyDescriptor age = new Described("age", getAge, setAge);
        PropertyDescriptor adult = new PropertyDescriptor("adult", Person.class.getMethod("isAdult"), null);
        show(name);
        show(age);
        show(adult);
        show(new PropertyDescriptor("title", Employee.class.getMethod("getTitle"),
            Employee.class.getMethod("setTitle", String.class)));

        Person person = new Employee();
        name.getWriteMethod().invoke(person, "Ada");
        age.getWriteMethod().invoke(person, 36);
        System.out.println(name.getReadMethod().invoke(person) + " " + age.getReadMethod().invoke(person)
            + " " + adult.getReadMethod().invoke(person));

        name.setShortDescription("the name");
        name.setValue("order", 1);
        System.out.println(name.getShortDescription() + " " + name.getValue("order") + " " + name.getValue("none"));
        System.out.println(name.equals(new PropertyDescriptor("name", getName, setName)) + " " + name.equals(age));

        IndexedPropertyDescriptor child = new IndexedPropertyDescriptor(
            "child", null, null, Person.class.getMethod("getChild", int.class), null);
        System.out.println(child.getIndexedPropertyType() + " " + child.getPropertyType()
            + " " + child.getIndexedReadMethod().invoke(person, 2));

        try {
            new PropertyDescriptor("name", getName, setAge);
        } catch (IntrospectionException e) {
            System.out.println("mismatch: " + e.getMessage());
        }
        try {
            new PropertyDescriptor("", getName, setName);
        } catch (IntrospectionException e) {
            System.out.println("no name: " + e.getMessage());
        }
    }
}
