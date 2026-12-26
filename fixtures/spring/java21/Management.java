import java.lang.management.ManagementFactory;
import java.lang.management.MemoryUsage;
import java.lang.management.OperatingSystemMXBean;
import java.lang.management.RuntimeMXBean;
import java.lang.management.ThreadMXBean;

/** What a program asks about itself. */
public class Management {
    public static void main(String[] args) {
        RuntimeMXBean runtime = ManagementFactory.getRuntimeMXBean();
        System.out.println(runtime.getSpecVersion() + " " + (runtime.getPid() == ProcessHandle.current().pid()) + " "
                + runtime.getName().startsWith(runtime.getPid() + "@"));
        System.out.println((runtime.getUptime() >= 0) + " "
                + (Math.abs(System.currentTimeMillis() - runtime.getStartTime()) < 60_000));
        System.out.println((runtime.getClassPath() != null) + " "
                + runtime.getSystemProperties().get("java.specification.version"));
        MemoryUsage heap = ManagementFactory.getMemoryMXBean().getHeapMemoryUsage();
        System.out.println((heap.getUsed() > 0) + " " + (heap.getUsed() <= heap.getCommitted()));
        OperatingSystemMXBean system = ManagementFactory.getOperatingSystemMXBean();
        System.out.println(system.getName().equals(System.getProperty("os.name")) + " "
                + (system.getAvailableProcessors() == Runtime.getRuntime().availableProcessors()));
        ThreadMXBean threads = ManagementFactory.getThreadMXBean();
        System.out.println((threads.getThreadCount() > 0) + " " + (threads.getAllThreadIds().length > 0));
        System.out.println((threads.getPeakThreadCount() >= threads.getThreadCount()) + " "
                + (threads.getTotalStartedThreadCount() >= threads.getThreadCount()));
        System.out.println((ManagementFactory.getClassLoadingMXBean().getLoadedClassCount() > 0) + " "
                + ManagementFactory.getClassLoadingMXBean().isVerbose());
        try {
            System.loadLibrary("missing");
        } catch (UnsatisfiedLinkError e) {
            System.out.println(e.getMessage().startsWith("no missing in java.library.path"));
        }
    }
}
