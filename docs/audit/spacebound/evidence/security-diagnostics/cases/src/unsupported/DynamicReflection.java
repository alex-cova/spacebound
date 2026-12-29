public class DynamicReflection {
    public void hidden() { System.out.println("hidden ran"); }

    public static void main(String[] args) throws Exception {
        String name = args.length > 0 ? args[0] : "DynamicReflection";
        String method = args.length > 1 ? args[1] : "hid" + "den".trim();
        Class<?> c = Class.forName(name);
        Object o = c.getDeclaredConstructor().newInstance();
        c.getMethod(method).invoke(o);
        System.out.println("done");
    }
}
