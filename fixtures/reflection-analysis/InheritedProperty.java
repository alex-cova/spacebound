import java.beans.PropertyDescriptor;

public class InheritedProperty {
    public static class Base<T> {
        private T value;
        public T getValue() { return value; }
        public void setValue(T value) { this.value = value; }
    }

    public static class Intermediate<U> extends Base<U> {}
    public static class Bean extends Intermediate<String> {}

    public static void main(String[] args) throws Exception {
        var property = new PropertyDescriptor("value", Bean.class);
        System.out.println(property.getPropertyType().getName());
        var bean = new Bean();
        property.getWriteMethod().invoke(bean, "inherited");
        System.out.println(property.getReadMethod().invoke(bean));
    }
}
