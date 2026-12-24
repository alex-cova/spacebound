/** An enum named only by its class literal: its initializer is never compiled. */
public class EnumToken {
    enum TokenOnly { M, N }

    public static void main(String[] args) {
        System.out.println(TokenOnly.class.isEnum());
        System.out.println(TokenOnly.class.getName());
    }
}
