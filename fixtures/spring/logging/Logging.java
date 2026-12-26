import java.io.ByteArrayOutputStream;
import java.util.logging.Level;
import java.util.logging.LogManager;
import java.util.logging.LogRecord;
import java.util.logging.Logger;
import java.util.logging.SimpleFormatter;
import java.util.logging.StreamHandler;

/** The JDK's own logging: levels, handlers, formatters, parents and who called. */
public class Logging {
    static class Plain extends java.util.logging.Formatter {
        @Override public String format(LogRecord r) {
            return r.getLevel() + " " + r.getLoggerName() + " " + r.getSourceClassName() + "." + r.getSourceMethodName()
                    + ": " + formatMessage(r) + (r.getThrown() == null ? "" : " " + r.getThrown()) + "\n";
        }
    }

    /** The JDK only keeps a weak reference to a logger, and so to its handlers. */
    private static final Logger log = Logger.getLogger("shop.cart");

    public static void main(String[] args) throws Exception {
        // For the handler that prints to the console, whose own format has the time.
        System.setProperty("java.util.logging.SimpleFormatter.format", "%4$s %2$s: %5$s%6$s%n");
        System.out.println(log.getName() + " " + log.getLevel() + " " + log.isLoggable(Level.INFO) + " " + log.isLoggable(Level.FINE));
        System.out.println((log == Logger.getLogger("shop.cart")) + " " + log.getParent().getName().isEmpty()
                + " " + log.getParent().getHandlers().length + " " + LogManager.getLogManager().getProperty("handlers"));
        ByteArrayOutputStream text = new ByteArrayOutputStream();
        StreamHandler handler = new StreamHandler(text, new Plain());
        handler.setLevel(Level.ALL);
        log.addHandler(handler);
        log.setUseParentHandlers(false);
        log.info("plain");
        log.fine("not yet");
        log.setLevel(Level.FINE);
        log.fine("now");
        log.log(Level.WARNING, "{0} of {1}", new Object[] {3, "five"});
        log.log(Level.SEVERE, "failed", new IllegalStateException("why"));
        log.fine(() -> "made late");
        log.logp(Level.CONFIG, "Some", "where", "said");
        Logger child = Logger.getLogger("shop.cart.item");
        child.info("from below " + child.getParent().getName());
        handler.flush();
        System.out.print(text);
        System.out.println(Level.parse("800") + " " + Level.parse("CONFIG").intValue());
        SimpleFormatter simple = new SimpleFormatter();
        LogRecord record = new LogRecord(Level.INFO, "hello");
        record.setInstant(java.time.Instant.EPOCH);
        record.setLoggerName("x");
        record.setSourceClassName("Some");
        record.setSourceMethodName("where");
        System.out.print(simple.format(record));
        Logger.getLogger("other").log(Level.WARNING, "to the console");
    }
}
