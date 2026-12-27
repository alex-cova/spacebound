import java.lang.reflect.Method;
import java.util.Properties;

/** Box constructors and constants, Character names, class-loader state and boot layers. */
public class RuntimeApis {
    private static void helper(int value) {}

    public static void main(String[] args) throws Exception {
        System.out.println(new Byte((byte) -3) + " " + new Short((short) 1234) + " " + new Integer("42")
                + " " + new Long("-77") + " " + new Float("1.5") + " " + new Double("2.25") + " " + new Character('Z'));
        System.out.println(new Float(1.5d) + " " + new Character('q'));
        System.out.println(Byte.valueOf((byte) 7).describeConstable());
        System.out.println(Short.valueOf((short) 8).describeConstable());
        System.out.println(Integer.valueOf(9).describeConstable() + " " + Integer.valueOf(9).resolveConstantDesc(null));
        System.out.println(Long.valueOf(10L).describeConstable() + " " + Long.valueOf(10L).resolveConstantDesc(null));
        System.out.println(Float.valueOf(1.5f).describeConstable() + " " + Float.valueOf(1.5f).resolveConstantDesc(null));
        System.out.println(Double.valueOf(2.5).describeConstable() + " " + Double.valueOf(2.5).resolveConstantDesc(null));
        System.out.println(Character.valueOf('x').describeConstable());
        System.out.println(Character.getName('A') + " " + Character.getName(0x1F600) + " " + Character.getName(0x4E00));
        try {
            Character.getName(-1);
        } catch (Throwable e) {
            System.out.println(e.getClass().getName() + ": " + e.getMessage());
        }
        System.out.println(Character.codePointOf("LATIN CAPITAL LETTER A"));
        try {
            Character.codePointOf("NO SUCH NAME");
        } catch (Throwable e) {
            System.out.println(e.getClass().getName() + ": " + e.getMessage());
        }
        System.out.println(System.getenv("PATH") != null);
        System.out.println(System.getenv().getClass().getName());
        Properties properties = System.getProperties();
        System.out.println(properties.containsKey("java.version") + " " + System.getProperty("java.version"));
        System.out.println(ClassLoader.getSystemClassLoader().isRegisteredAsParallelCapable()
                + " " + ClassLoader.getPlatformClassLoader().isRegisteredAsParallelCapable()
                + " " + new ClassLoader() {}.isRegisteredAsParallelCapable());
        ClassLoader loader = new ClassLoader() {};
        loader.setDefaultAssertionStatus(true);
        loader.setPackageAssertionStatus("p", true);
        loader.setClassAssertionStatus("x", true);
        loader.clearAssertionStatus();
        Method helper = RuntimeApis.class.getDeclaredMethod("helper", int.class);
        System.out.println(helper.getAnnotatedParameterTypes().length);
        System.out.println(ModuleLayer.boot().parents().size()
                + " " + ModuleLayer.boot().parents().get(0).toString().isEmpty());
        System.out.println(ModuleLayer.empty().toString().isEmpty()
                + " " + ModuleLayer.empty().parents().isEmpty()
                + " " + ModuleLayer.empty().modules().isEmpty()
                + " " + ModuleLayer.empty().configuration().modules().isEmpty());
        Runtime.getRuntime().gc();
        System.out.println("gc-ok");
    }
}
