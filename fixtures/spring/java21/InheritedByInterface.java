import java.util.concurrent.atomic.AtomicInteger;
import java.util.concurrent.atomic.AtomicReference;

/** Methods of an interface that a class has from its superclass, one of the JDK. */
public class InheritedByInterface {
    interface Holder<T> {
        T get();
        void set(T value);
        T getAndSet(T value);
        boolean compareAndSet(T old, T next);
        String name();
    }

    static final class Named<T> extends AtomicReference<T> implements Holder<T> {
        private static final long serialVersionUID = 1;
        private final String name;

        Named(String name) {
            this.name = name;
        }

        @Override
        public String name() {
            return name;
        }
    }

    interface Counter {
        int incrementAndGet();
        int intValue();
    }

    static final class Steps extends AtomicInteger implements Counter {
        private static final long serialVersionUID = 1;
    }

    interface Problem {
        String getMessage();
        String getLocalizedMessage();
        Throwable getCause();
        StackTraceElement[] getStackTrace();
        Throwable[] getSuppressed();
        Throwable initCause(Throwable cause);
        void addSuppressed(Throwable other);
        void setStackTrace(StackTraceElement[] trace);
        Throwable fillInStackTrace();
        void printStackTrace(java.io.PrintStream out);
    }

    static final class Failure extends RuntimeException implements Problem {
        private static final long serialVersionUID = 1;

        Failure(String message) {
            super(message);
        }
    }

    interface Constant {
        String name();
        int ordinal();
        Class<?> getDeclaringClass();
    }

    enum Size implements Constant {
        SMALL, LARGE
    }

    interface Worker {
        String getName();
        void setName(String name);
        void start();
        void join() throws InterruptedException;
        boolean isAlive();
        boolean isDaemon();
        void setDaemon(boolean daemon);
        int getPriority();
        long threadId();
        void interrupt();
        boolean isInterrupted();
        Thread.State getState();
        ThreadGroup getThreadGroup();
        ClassLoader getContextClassLoader();
        boolean isVirtual();
        void run();
    }

    static final class Task extends Thread implements Worker {
        @Override
        public void run() {
            System.out.println("runs in " + Thread.currentThread().getName());
        }
    }

    interface Entry<T> {
        T get();
        void clear();
        boolean refersTo(T object);
        boolean enqueue();
    }

    static final class Weak<T> extends java.lang.ref.WeakReference<T> implements Entry<T> {
        Weak(T object) {
            super(object);
        }
    }

    static final class Soft<T> extends java.lang.ref.SoftReference<T> implements Entry<T> {
        Soft(T object) {
            super(object);
        }
    }

    interface Loader {
        Class<?> loadClass(String name) throws ClassNotFoundException;
        ClassLoader getParent();
        java.net.URL getResource(String name);
        String getName();
    }

    static final class OwnLoader extends ClassLoader implements Loader {
        OwnLoader(ClassLoader parent) {
            super("own", parent);
        }
    }

    interface Local<T> {
        T get();
        void set(T value);
        void remove();
    }

    static final class OwnLocal<T> extends ThreadLocal<T> implements Local<T> {
    }

    static Holder<String> make(String name) {
        return new Named<>(name);
    }

    public static void main(String[] args) throws Exception {
        Holder<String> holder = make("a");
        System.out.println(holder.get());
        holder.set("one");
        System.out.println(holder.getAndSet("two") + holder.get() + holder.compareAndSet("x", "y") + holder.name());
        Counter counter = new Steps();
        System.out.println(counter.incrementAndGet() + counter.intValue());

        Problem problem = new Failure("bad");
        System.out.println(problem.getMessage() + " " + problem.getLocalizedMessage() + " " + problem.getCause());
        problem.addSuppressed(new IllegalStateException("other"));
        problem.initCause(new IllegalArgumentException("cause"));
        System.out.println(problem.getSuppressed()[0] + " " + problem.getCause() + " " + problem.getStackTrace()[0].getMethodName());
        problem.setStackTrace(new StackTraceElement[0]);
        System.out.println(problem.getStackTrace().length + " " + problem.fillInStackTrace());

        Constant constant = args.length == 0 ? Size.LARGE : Size.SMALL;
        System.out.println(constant.name() + constant.ordinal() + constant.getDeclaringClass());

        Worker worker = new Task();
        worker.setName("w");
        worker.setDaemon(true);
        System.out.println(worker.getName() + worker.isAlive() + worker.isDaemon() + worker.getPriority() + worker.getState()
                + (worker.threadId() > 0) + worker.isInterrupted() + worker.getThreadGroup().getName()
                + (worker.getContextClassLoader() != null) + worker.isVirtual());
        worker.start();
        worker.join();
        worker.interrupt();
        worker.run();

        String text = "kept";
        for (Entry<String> entry : java.util.List.of(new Weak<>(text), new Soft<>(text))) {
            System.out.println(entry.get() + entry.refersTo(text) + entry.enqueue());
            entry.clear();
            System.out.println(entry.get());
        }

        Loader loader = new OwnLoader(InheritedByInterface.class.getClassLoader());
        System.out.println(loader.loadClass("java.lang.String") + " " + (loader.getParent() != null) + " " + loader.getName()
                + " " + loader.getResource("missing"));

        Local<String> local = new OwnLocal<>();
        local.set("here");
        System.out.print(local.get());
        local.remove();
        System.out.println(local.get());
    }
}
