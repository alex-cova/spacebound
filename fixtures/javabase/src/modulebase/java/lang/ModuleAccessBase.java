package java.lang;

import java.lang.annotation.Annotation;
import java.lang.module.ModuleDescriptor;
import java.util.Set;

/** Module reads, exports, opens, uses, descriptors and packages from inside java.base. */
public class ModuleAccessBase {
    static void show(String label, Runnable action) {
        try {
            action.run();
            System.out.println(label + " ok");
        } catch (Throwable e) {
            System.out.println(label + " " + e.getClass().getName() + ": " + e.getMessage());
        }
    }

    public static void run(Module app, Module xml) throws Exception {
        Module base = ModuleAccessBase.class.getModule();
        System.out.println("caller=" + base.getName() + " named=" + base.isNamed()
                + " appNamed=" + app.isNamed() + " appName=" + app.getName()
                + " baseReadsXml=" + base.canRead(xml));
        base.addReads(xml);
        System.out.println("afterAddReads=" + base.canRead(xml));

        System.out.println("exportedBefore=" + base.isExported("sun.nio.ch", app)
                + " allBefore=" + base.isExported("sun.nio.ch")
                + " openBefore=" + base.isOpen("sun.nio.ch", app));
        base.addExports("sun.nio.ch", app);
        System.out.println("exportedAfter=" + base.isExported("sun.nio.ch", app)
                + " allAfter=" + base.isExported("sun.nio.ch")
                + " openAfterExport=" + base.isOpen("sun.nio.ch", app));
        base.addOpens("sun.nio.ch", app);
        System.out.println("openAfter=" + base.isOpen("sun.nio.ch", app));

        System.out.println("langExported=" + base.isExported("java.lang", app)
                + " langAll=" + base.isExported("java.lang")
                + " langOpen=" + base.isOpen("java.lang", app));
        show("badExport", () -> base.addExports("no.such.pkg", app));
        show("nullPackage", () -> base.addExports(null, app));
        show("nullTarget", () -> base.addExports("sun.nio.ch", null));
        show("nullReads", () -> base.addReads(null));

        base.addUses(Runnable.class);
        System.out.println("canUse=" + base.canUse(Runnable.class));
        show("nullUse", () -> base.canUse(null));

        ModuleDescriptor descriptor = base.getDescriptor();
        System.out.println("descriptor=" + (descriptor == null ? "null" : descriptor.name()));
        Set<String> packages = base.getPackages();
        System.out.println("packages=" + packages.contains("java.lang") + " "
                + packages.contains("sun.nio.ch") + " " + packages.contains("no.such.pkg"));
        Annotation[] annotations = base.getAnnotations();
        System.out.println("annotations=" + annotations.length + " "
                + (base.getAnnotation(Deprecated.class) == null) + " " + base.getDeclaredAnnotations().length);
        System.out.println("layer=" + (base.getLayer() != null));

        Module unnamed = app;
        System.out.println("unnamed=" + unnamed.getName() + " " + unnamed.getLayer() + " "
                + (unnamed.getDescriptor() == null) + " " + unnamed.canRead(base) + " "
                + unnamed.getPackages().contains("fixture.app"));
        System.out.println("unnamedAdd=" + (unnamed.addReads(base) == unnamed) + " "
                + (unnamed.addExports("java.lang", unnamed) == unnamed) + " "
                + (unnamed.addOpens("java.lang", unnamed) == unnamed) + " "
                + (unnamed.addUses(Runnable.class) == unnamed) + " " + unnamed.isExported("java.lang")
                + " " + unnamed.isOpen("java.lang") + " " + unnamed.canUse(String.class));
    }
}
