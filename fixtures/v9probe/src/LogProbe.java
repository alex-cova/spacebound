import org.apache.commons.logging.Log;
import org.apache.commons.logging.LogFactory;

/** v9 commons-logging rows: checks answer false, writes are dropped. */
public class LogProbe {
    public static void main(String[] args) {
        Log byClass = LogFactory.getLog(LogProbe.class);
        Log byName = LogFactory.getLog("probe");
        System.out.println("shared=" + (byClass == byName));
        System.out.println("levels=" + byClass.isTraceEnabled() + "," + byClass.isDebugEnabled()
            + "," + byClass.isInfoEnabled() + "," + byClass.isWarnEnabled()
            + "," + byClass.isErrorEnabled() + "," + byClass.isFatalEnabled());
        RuntimeException boom = new RuntimeException("boom");
        byClass.trace("dropped");
        byClass.debug("dropped");
        byClass.info("dropped");
        byClass.warn("dropped");
        byClass.error("dropped");
        byClass.fatal("dropped");
        byName.trace("dropped", boom);
        byName.debug("dropped", boom);
        byName.info("dropped", boom);
        byName.warn("dropped", boom);
        byName.error("dropped", boom);
        byName.fatal("dropped", boom);
        System.out.println("done");
    }
}
