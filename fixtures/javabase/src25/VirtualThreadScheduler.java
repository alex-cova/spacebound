import java.lang.management.ManagementFactory;
import jdk.management.VirtualThreadSchedulerMXBean;

/** The virtual-thread scheduler bean when continuations are not supported. */
public class VirtualThreadScheduler {
    public static void main(String[] args) throws Exception {
        VirtualThreadSchedulerMXBean bean =
                ManagementFactory.getPlatformMXBean(VirtualThreadSchedulerMXBean.class);
        System.out.println("bean=" + (bean != null));
        System.out.println("parallelism=" + bean.getParallelism());
        System.out.println("pool=" + bean.getPoolSize());
        System.out.println("mounted=" + bean.getMountedVirtualThreadCount());
        System.out.println("queued=" + bean.getQueuedVirtualThreadCount());
        try {
            bean.setParallelism(1);
            System.out.println("set=ok");
        } catch (Throwable error) {
            System.out.println("set=" + error.getClass().getName());
        }
        Thread virtual = Thread.ofVirtual().name("scheduler-probe").start(() -> {});
        virtual.join();
        System.out.println("virtual=" + virtual.isVirtual() + " state=" + virtual.getState());
    }
}
