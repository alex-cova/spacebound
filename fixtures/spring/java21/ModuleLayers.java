import java.util.Optional;

/** The modules that a program on the class path runs with. */
public class ModuleLayers {
    public static void main(String[] args) {
        ModuleLayer boot = ModuleLayer.boot();
        Optional<Module> logging = boot.findModule("java.logging");
        System.out.println(logging);
        System.out.println(boot.findModule("java.base").get() == String.class.getModule());
        System.out.println(boot.findModule("no.such.module") + " " + boot.findModule("jdk.incubator.vector"));
        System.out.println(boot.findLoader("java.base") + " " + (boot.findLoader("java.sql") == ClassLoader.getPlatformClassLoader()));
        try {
            boot.findLoader("no.such.module");
        } catch (IllegalArgumentException e) {
            System.out.println(e.getMessage());
        }
        System.out.println(boot.modules().contains(Object.class.getModule()) + " " + boot.modules().contains(ModuleLayers.class.getModule()));
        System.out.println(Class.forName(Object.class.getModule(), "java.lang.String") + " " + Class.forName(Object.class.getModule(), "ModuleLayers"));
    }
}
