/** Closed-image reflection: Class.forName and Class[] store class tokens. */
public final class ClassForName {
    public static void main(String[] args) throws Exception {
        Class<?> self = Class.forName("ClassForName");
        Class<?>[] types = new Class<?>[2];
        types[0] = self;
        types[1] = String.class;
        System.out.println(self.getName());
        System.out.println(types.length);
        try {
            Class.forName("not.in.the.image.DoesNotExist");
            System.out.println("unexpected");
        } catch (ClassNotFoundException e) {
            System.out.println("cnfe-ok");
        }
    }
}