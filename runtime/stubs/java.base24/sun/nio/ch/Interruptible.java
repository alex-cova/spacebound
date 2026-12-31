package sun.nio.ch;

/** JDK 24's interface, for the compiler only. See scripts/build-runtime-classes.sh. */
public interface Interruptible {
    void interrupt(Thread target);

    void postInterrupt();
}
