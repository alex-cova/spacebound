import java.util.Map;
import java.util.Properties;

/** System properties and variables as objects, shutdown hooks, exit, and small numbers. */
public class SystemState {
    public static void main(String[] args) {
        System.setProperty("before", "1");
        Properties properties = System.getProperties();
        System.out.println(
                properties.getProperty("before")
                        + " "
                        + properties.containsKey("java.version")
                        + " "
                        + (properties == System.getProperties()));
        System.setProperty("after", "2");
        properties.setProperty("direct", "3");
        System.out.println(
                properties.getProperty("after")
                        + " "
                        + System.getProperty("direct")
                        + " "
                        + System.clearProperty("before")
                        + " "
                        + properties.getProperty("before")
                        + " "
                        + System.getProperty("before", "none"));

        Map<String, String> variables = System.getenv();
        System.out.println(
                variables.get("PATH").equals(System.getenv("PATH"))
                        + " "
                        + variables.equals(Map.copyOf(variables)));
        try {
            variables.put("a", "b");
        } catch (UnsupportedOperationException e) {
            System.out.println(e);
        }

        System.out.println(
                Byte.decode("-0x10")
                        + " "
                        + Short.decode("#7f")
                        + " "
                        + Byte.valueOf("12")
                        + " "
                        + Short.valueOf("-300")
                        + " "
                        + Short.compare((short) 3, (short) 5)
                        + " "
                        + Byte.valueOf("12").intValue());
        try {
            Byte.decode("200");
        } catch (NumberFormatException e) {
            System.out.println(e);
        }

        Runtime runtime = Runtime.getRuntime();
        Thread hook = new Thread(() -> System.out.println("hook " + System.getProperty("after")));
        Thread removed = new Thread(() -> System.out.println("removed"));
        runtime.addShutdownHook(hook);
        runtime.addShutdownHook(removed);
        try {
            runtime.addShutdownHook(hook);
        } catch (IllegalArgumentException e) {
            System.out.println(e);
        }
        System.out.println(
                runtime.removeShutdownHook(removed) + " " + runtime.removeShutdownHook(removed));
        System.gc();
        System.exit(3);
        System.out.println("not reached");
    }
}
