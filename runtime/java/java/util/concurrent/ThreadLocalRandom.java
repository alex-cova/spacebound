package java.util.concurrent;

import java.util.Random;
import java.util.stream.DoubleStream;
import java.util.stream.IntStream;
import java.util.stream.LongStream;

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

    @Override
    public boolean nextBoolean() {
        return super.nextBoolean();
    }

    @Override
    public int nextInt() {
        return super.nextInt();
    }

    @Override
    public int nextInt(int bound) {
        return super.nextInt(bound);
    }

    @Override
    public int nextInt(int origin, int bound) {
        return super.nextInt(origin, bound);
    }

    @Override
    public long nextLong() {
        return super.nextLong();
    }

    @Override
    public long nextLong(long bound) {
        return super.nextLong(bound);
    }

    @Override
    public long nextLong(long origin, long bound) {
        return super.nextLong(origin, bound);
    }

    @Override
    public float nextFloat() {
        return super.nextFloat();
    }

    @Override
    public float nextFloat(float bound) {
        return super.nextFloat(bound);
    }

    @Override
    public float nextFloat(float origin, float bound) {
        return super.nextFloat(origin, bound);
    }

    @Override
    public double nextDouble() {
        return super.nextDouble();
    }

    @Override
    public double nextDouble(double bound) {
        return super.nextDouble(bound);
    }

    @Override
    public double nextDouble(double origin, double bound) {
        return super.nextDouble(origin, bound);
    }

    @Override
    public IntStream ints() {
        return super.ints();
    }

    @Override
    public IntStream ints(long streamSize) {
        return super.ints(streamSize);
    }

    @Override
    public IntStream ints(int origin, int bound) {
        return super.ints(origin, bound);
    }

    @Override
    public IntStream ints(long streamSize, int origin, int bound) {
        return super.ints(streamSize, origin, bound);
    }

    @Override
    public LongStream longs() {
        return super.longs();
    }

    @Override
    public LongStream longs(long streamSize) {
        return super.longs(streamSize);
    }

    @Override
    public LongStream longs(long origin, long bound) {
        return super.longs(origin, bound);
    }

    @Override
    public LongStream longs(long streamSize, long origin, long bound) {
        return super.longs(streamSize, origin, bound);
    }

    @Override
    public DoubleStream doubles() {
        return super.doubles();
    }

    @Override
    public DoubleStream doubles(long streamSize) {
        return super.doubles(streamSize);
    }

    @Override
    public DoubleStream doubles(double origin, double bound) {
        return super.doubles(origin, bound);
    }

    @Override
    public DoubleStream doubles(long streamSize, double origin, double bound) {
        return super.doubles(streamSize, origin, bound);
    }
}
