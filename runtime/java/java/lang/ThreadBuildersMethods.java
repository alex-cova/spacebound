package java.lang;

import java.util.Objects;
import java.util.concurrent.Executor;

/** A method that replaces the one of <code>ThreadBuilders</code>. See the README of these sources. */
final class ThreadBuildersMethods {
    static Thread newVirtualThread(Executor scheduler, String name, int characteristics, Runnable task) {
        if (scheduler != null) {
            throw new UnsupportedOperationException();
        }
        return new VirtualThread(name == null ? "" : name, characteristics, Objects.requireNonNull(task));
    }
}
