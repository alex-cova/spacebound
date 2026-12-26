package java.lang;

import java.util.Locale;

/** A virtual thread. Here it has a thread of the system for itself, like the ones of a JVM without continuations. */
final class VirtualThread extends BaseVirtualThread {
    VirtualThread(String name, int characteristics, Runnable task) {
        super(name, characteristics, task);
        setDaemon(true);
    }

    @Override
    public String toString() {
        StringBuilder text = new StringBuilder("VirtualThread[#").append(threadId());
        if (!getName().isEmpty()) {
            text.append(",").append(getName());
        }
        return text.append("]/").append(getState().toString().toLowerCase(Locale.ROOT)).toString();
    }
}
