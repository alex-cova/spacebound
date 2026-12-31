import java.util.concurrent.Exchanger;
import java.util.concurrent.atomic.AtomicBoolean;
import java.util.concurrent.atomic.AtomicMarkableReference;
import java.util.concurrent.atomic.AtomicReference;
import java.util.concurrent.atomic.AtomicStampedReference;
import java.util.concurrent.atomic.LongAccumulator;
import java.util.concurrent.atomic.LongAdder;

/** VarHandles that JDK 25 finds through jdk.internal.invoke.MhUtil. */
public class MhUtilVarHandles {
    public static void main(String[] args) throws Exception {
        AtomicBoolean flag = new AtomicBoolean();
        System.out.println(flag.compareAndSet(false, true) + " " + flag.get());
        AtomicReference<String> reference = new AtomicReference<>("a");
        System.out.println(reference.compareAndSet("a", "b") + " " + reference.get());
        AtomicMarkableReference<String> markable = new AtomicMarkableReference<>("x", false);
        System.out.println(markable.compareAndSet("x", "y", false, true) + " "
                + markable.getReference() + " " + markable.isMarked());
        AtomicStampedReference<String> stamped = new AtomicStampedReference<>("x", 1);
        System.out.println(stamped.compareAndSet("x", "y", 1, 2) + " "
                + stamped.getReference() + " " + stamped.getStamp());
        LongAdder adder = new LongAdder();
        for (int i = 0; i < 100; i++) {
            adder.add(i);
        }
        System.out.println(adder.sum());
        LongAccumulator accumulator = new LongAccumulator(Long::sum, 0);
        accumulator.accumulate(5);
        accumulator.accumulate(7);
        System.out.println(accumulator.get());
        Exchanger<String> exchanger = new Exchanger<>();
        Thread thread = new Thread(() -> {
            try {
                exchanger.exchange("from-worker");
            } catch (InterruptedException e) {
                throw new RuntimeException(e);
            }
        });
        thread.start();
        String exchanged = exchanger.exchange("from-main");
        thread.join();
        System.out.println("exchange=" + exchanged);
    }
}
