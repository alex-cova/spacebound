/** Makes an object of a class of a library by its name. The library has metadata for a method of the class only. */
public class NamedLibrary {
    @SuppressWarnings("deprecation")
    public static void main(String[] args) throws ReflectiveOperationException {
        System.out.println(Class.forName("stock.Store").newInstance());
    }
}
