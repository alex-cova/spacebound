/** The modules of packages that newer JDKs added, moved or removed. */
public class PlatformPackages {
    public static void main(String[] args) {
        String[] packages = {
            "java.lang", "java.lang.classfile", "java.applet", "javax.sound", "jdk.internal.random",
            "jdk.internal.lang.stable", "sun.security.ec", "sun.security.action", "jdk.management",
        };
        Module unnamed = PlatformPackages.class.getModule();
        for (String name : packages) {
            for (String module : new String[] {"java.base", "java.desktop", "jdk.crypto.ec", "jdk.management"}) {
                var found = ModuleLayer.boot().findModule(module);
                if (found.isPresent() && found.get().getPackages().contains(name)) {
                    System.out.println(name + " " + module + " " + found.get().isExported(name, unnamed));
                }
            }
        }
    }
}
