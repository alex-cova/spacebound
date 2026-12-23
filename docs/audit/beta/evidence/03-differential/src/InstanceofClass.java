public class InstanceofClass {
    public static void main(String[] args) {
        Object o = new Object();
        System.out.println("objInstClass=" + (o instanceof Class));
        System.out.println("clsInstClass=" + (Object.class instanceof Class));
        System.out.println("getClass=" + o.getClass().getName());
        System.out.println("className=" + Object.class.getName());
        try {
            Object c = Object.class;
            System.out.println("cast=" + ((Class<?>) c).getName());
        } catch (Throwable t) {
            System.out.println("cast-fail=" + t.getClass().getName());
        }
    }
}
