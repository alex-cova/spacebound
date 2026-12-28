import java.beans.BeanInfo;
import java.beans.IntrospectionException;
import java.beans.Introspector;
import java.beans.PropertyChangeListener;
import java.beans.PropertyChangeSupport;
import java.beans.PropertyDescriptor;
import java.beans.PropertyEditorManager;
import java.lang.reflect.Method;
import java.util.List;

/** What java.beans finds in classes, also where a superclass has type parameters. */
public class BeanDescriptions {
    public static class Base<T, L extends List<T>> {
        private T value;
        private L all;

        public T getValue() {
            return value;
        }

        public void setValue(T value) {
            this.value = value;
        }

        public L getAll() {
            return all;
        }

        public void setAll(L all) {
            this.all = all;
        }
    }

    public static class Item extends Base<String, List<String>> {
        private int size = 3;
        private final PropertyChangeSupport changes = new PropertyChangeSupport(this);

        public int getSize() {
            return size;
        }

        public void setSize(int size) {
            changes.firePropertyChange("size", this.size, size);
            this.size = size;
        }

        public boolean isOpen() {
            return true;
        }

        public String getName(int index) {
            return "name" + index;
        }

        public void addPropertyChangeListener(PropertyChangeListener listener) {
            changes.addPropertyChangeListener(listener);
        }

        public void removePropertyChangeListener(PropertyChangeListener listener) {
            changes.removePropertyChangeListener(listener);
        }
    }

    public static void main(String[] args) throws Exception {
        BeanInfo info = Introspector.getBeanInfo(Item.class);
        for (PropertyDescriptor property : info.getPropertyDescriptors()) {
            System.out.println(property.getClass().getSimpleName() + " " + property.getName() + " " + property.getPropertyType()
                    + " " + property.getReadMethod() + " " + property.getWriteMethod() + " " + property.isBound());
        }
        for (var events : info.getEventSetDescriptors()) {
            System.out.println(events.getName() + " " + events.getListenerType() + " " + events.getAddListenerMethod());
        }
        System.out.println(info.getMethodDescriptors().length + " " + info.getBeanDescriptor().getName());
        System.out.println(Introspector.getBeanInfo(Item.class, Base.class).getPropertyDescriptors().length);
        System.out.println(Introspector.decapitalize("FooBar") + Introspector.decapitalize("URL"));

        Item item = new Item();
        item.addPropertyChangeListener(e -> System.out.println(e.getPropertyName() + " " + e.getOldValue() + " " + e.getNewValue()));
        PropertyDescriptor size = new PropertyDescriptor("size", Item.class);
        Method write = size.getWriteMethod();
        write.invoke(item, 8);
        System.out.println(size.getReadMethod().invoke(item));
        PropertyDescriptor value = new PropertyDescriptor("value", Item.class);
        System.out.println(value.getPropertyType() + " " + value.getWriteMethod());
        try {
            new PropertyDescriptor("missing", Item.class);
        } catch (IntrospectionException e) {
            System.out.println(e.getMessage());
        }
        var editor = PropertyEditorManager.findEditor(int.class);
        editor.setAsText("12");
        System.out.println(editor.getValue());
    }
}
