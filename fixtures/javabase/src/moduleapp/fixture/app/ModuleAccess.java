package fixture.app;

/** Main in the unnamed module: the patched java.base helper runs in java.base. */
public class ModuleAccess {
    public static void main(String[] args) throws Exception {
        Module app = ModuleAccess.class.getModule();
        Module xml = javax.xml.parsers.DocumentBuilderFactory.class.getModule();
        Class<?> baseType = Class.forName("java.lang.ModuleAccessBase");
        baseType.getMethod("run", Module.class, Module.class).invoke(null, app, xml);
        try {
            String.class.getModule().addReads(app);
            System.out.println("cross=allowed");
        } catch (Throwable e) {
            System.out.println("cross=" + e.getClass().getName());
        }
        System.out.println("app=" + app.isNamed() + " " + (app.getName() == null));
    }
}
