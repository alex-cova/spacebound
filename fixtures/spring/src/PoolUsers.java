import java.util.Arrays;
import java.util.concurrent.CompletableFuture;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.Flow;
import java.util.concurrent.Phaser;
import java.util.concurrent.SubmissionPublisher;

/** Classes of the JDK that work on the common pool. */
public class PoolUsers {
    public static void main(String[] args) throws Exception {
        arrays();
        maps();
        phaser();
        publisher();
    }

    private static void arrays() {
        Integer[] numbers = new Integer[50_000];
        int seed = 7;
        for (int i = 0; i < numbers.length; i++) {
            seed = seed * 1103515245 + 12345;
            numbers[i] = seed;
        }
        Integer[] sorted = numbers.clone();
        Arrays.sort(sorted);
        Arrays.parallelSort(numbers);
        System.out.println(Arrays.equals(numbers, sorted));
        long[] sums = new long[20_000];
        Arrays.fill(sums, 3);
        Arrays.parallelPrefix(sums, Long::sum);
        System.out.println(sums[0] + " " + sums[9_999] + " " + sums[19_999]);
    }

    private static void maps() {
        ConcurrentHashMap<Integer, Integer> map = new ConcurrentHashMap<>();
        for (int i = 0; i < 2000; i++) {
            map.put(i, i);
        }
        System.out.println(map.reduceValues(10, Integer::sum));
        Integer found = map.search(1, (key, value) -> value == 77 ? key : null);
        System.out.println(found);
    }

    private static void phaser() {
        Phaser phaser = new Phaser(1);
        for (int i = 0; i < 3; i++) {
            phaser.register();
            CompletableFuture.runAsync(phaser::arriveAndDeregister);
        }
        System.out.println(phaser.arriveAndAwaitAdvance() + " " + phaser.getRegisteredParties());
    }

    private static void publisher() throws InterruptedException {
        CountDownLatch done = new CountDownLatch(1);
        StringBuffer received = new StringBuffer();
        SubmissionPublisher<String> publisher = new SubmissionPublisher<>();
        publisher.subscribe(new Flow.Subscriber<String>() {
            private Flow.Subscription subscription;

            @Override
            public void onSubscribe(Flow.Subscription subscription) {
                this.subscription = subscription;
                subscription.request(1);
            }

            @Override
            public void onNext(String item) {
                received.append(item).append(' ');
                subscription.request(1);
            }

            @Override
            public void onError(Throwable error) {
                done.countDown();
            }

            @Override
            public void onComplete() {
                done.countDown();
            }
        });
        for (int i = 0; i < 20; i++) {
            publisher.submit("item" + i);
        }
        publisher.close();
        done.await();
        System.out.println(received);
    }
}
