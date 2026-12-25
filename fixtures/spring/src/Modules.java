import java.lang.module.ModuleFinder;
import java.lang.module.ResolvedModule;
import java.util.List;
import java.util.Set;
import java.util.stream.Collectors;

/** The modules of classes. */
public class Modules {
    static void show(Class<?> type) {
        Module module = type.getModule();
        String name = type.getPackageName();
        System.out.println(
                module.getName()
                        + " "
                        + module.isNamed()
                        + " "
                        + module.isExported(name)
                        + " "
                        + module.isExported(name, Modules.class.getModule())
                        + " "
                        + module.isExported(name, module)
                        + " "
                        + module.isOpen(name, Modules.class.getModule()));
    }

    public static void main(String[] args) throws ClassNotFoundException {
        show(Modules.class);
        show(String.class);
        show(List.class);
        show(List.of(1).getClass());
        System.out.println(String.class.getModule());
        System.out.println(String.class.getModule() == Integer.class.getModule());
        System.out.println(String.class.getModule().equals(Modules.class.getModule()));
        System.out.println(int[].class.getModule() == int.class.getModule());
        System.out.println(Modules[].class.getModule() == Modules.class.getModule());
        System.out.println(
                Modules.class.getModule() == Modules.class.getClassLoader().getUnnamedModule());
        System.out.println(Modules.class.getModule().toString().startsWith("unnamed module @"));
        Set<String> system =
                ModuleFinder.ofSystem().findAll().stream()
                        .map(reference -> reference.descriptor().name())
                        .collect(Collectors.toSet());
        System.out.println(system.contains("java.base") + " " + system.contains("spring.core"));
        System.out.println(
                ModuleLayer.boot().configuration().modules().stream()
                        .map(ResolvedModule::name)
                        .filter(name -> !system.contains(name))
                        .toList());
    }
}
