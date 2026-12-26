package java.util.concurrent;

import java.util.Random;

/**
 * A generator for each thread. The JDK's class keeps the seeds in fields of
 * <code>Thread</code>, which the runtime does not have.
 */
public final class ThreadLocalRandom extends Random {
    private static final long serialVersionUID = -5851777807851030925L;
    private static final ThreadLocal<ThreadLocalRandom> GENERATORS = ThreadLocal.withInitial(ThreadLocalRandom::new);

    private final boolean initialized;

    private ThreadLocalRandom() {
        initialized = true;
    }

    public static ThreadLocalRandom current() {
        return GENERATORS.get();
    }

    @Override
    public void setSeed(long seed) {
        if (initialized) {
            throw new UnsupportedOperationException();
        }
        super.setSeed(seed);
    }
}
