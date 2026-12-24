import java.beans.PropertyChangeEvent;
import java.beans.PropertyEditor;
import java.beans.PropertyEditorSupport;

/** Text conversion the way Spring's own property editors do it. */
public class PropertyEditors {
    static class TrimEditor extends PropertyEditorSupport {
        @Override
        public void setAsText(String text) {
            setValue(text == null ? null : text.trim());
        }
    }

    static class SizeEditor extends PropertyEditorSupport {
        @Override
        public void setAsText(String text) {
            try {
                setValue(Integer.valueOf(text));
            } catch (NumberFormatException e) {
                throw new IllegalArgumentException("not a size: " + text);
            }
        }

        @Override
        public String getAsText() {
            return getValue() + "px";
        }
    }

    static void convert(PropertyEditor editor, String text) {
        try {
            editor.setAsText(text);
            System.out.println(editor.getAsText() + " / " + editor.getValue());
        } catch (IllegalArgumentException e) {
            System.out.println("rejected: " + e.getMessage());
        }
    }

    public static void main(String[] args) {
        PropertyEditor trim = new TrimEditor();
        trim.addPropertyChangeListener(event -> System.out.println("changed " + event.getPropertyName()));
        convert(trim, "  text ");
        convert(trim, null);
        convert(new SizeEditor(), "12");
        convert(new SizeEditor(), "wide");
        PropertyEditor plain = new PropertyEditorSupport();
        convert(plain, null);
        plain.setValue(Boolean.TRUE);
        convert(plain, "text");
        System.out.println(plain.getTags() == null);
        PropertyChangeEvent event = new PropertyChangeEvent("bean", "size", 1, 2);
        System.out.println(event.getPropertyName() + " " + event.getOldValue() + " " + event.getNewValue()
            + " " + event.getSource());
    }
}
