/** Loaded application class literal (policy 3a). */
public final class ClassLiteral {
    public static void main(String[] args) {
        Object token = ClassLiteral.class;
        if (token == null) {
            System.out.println("null");
            return;
        }
        System.out.println("class-literal-ok");
    }
}