import java.util.Arrays;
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
        System.out.println(sorted(boot));
        System.out.println(sorted(boot.configuration()));
        System.out.println("[" + text(ModuleLayer.empty()) + text(ModuleLayer.empty().configuration()) + "]");
    }

    /** What an object says that the caller knows nothing of. */
    private static String text(Object value) {
        return String.valueOf(value);
    }

    /** The names, in an order that does not change from run to run. */
    private static String sorted(Object value) {
        String[] names = text(value).split(", ");
        Arrays.sort(names);
        return String.join(" ", names);
    }
}
