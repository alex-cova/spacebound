import java.util.List;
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
        if (args.length > 0) {
            // Jetty can define layers, which a native program can't. It needs to compile all the same.
            ModuleLayer.Controller controller = ModuleLayer.defineModulesWithOneLoader(boot.configuration(), List.of(boot), null);
            controller.addReads(boot.modules().iterator().next(), Object.class.getModule());
            System.out.println(ModuleLayer.defineModules(boot.configuration(), List.of(controller.layer()), name -> null));
        }
        System.out.println(boot.configuration().findModule("java.xml").flatMap(m -> m.reference().location()) + " " + boot.configuration().findModule("none"));
        System.out.println(boot.configuration().findModule("java.base").get().configuration() == boot.configuration());
        System.out.println(String.class.getModule().getLayer() == boot);
        System.out.println(Class.forName(Object.class.getModule(), "java.lang.String") + " " + Class.forName(Object.class.getModule(), "ModuleLayers"));
    }
}
