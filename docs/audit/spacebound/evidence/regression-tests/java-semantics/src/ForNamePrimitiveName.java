// Class.forName takes binary names only: primitive names and slashed names throw
// ClassNotFoundException on the JVM.
public class ForNamePrimitiveName {
    public static void main(String[] args) {
        for (String n : new String[]{"int", "void", "boolean", "java/lang/String", "java.lang.String"}) {
            try {
                System.out.println(n + " = " + Class.forName(n).getName());
            } catch (ClassNotFoundException e) {
                System.out.println(n + " = ClassNotFoundException " + e.getMessage());
            }
        }
    }
}
