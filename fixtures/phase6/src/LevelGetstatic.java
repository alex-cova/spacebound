import java.util.logging.Level;

public final class LevelGetstatic {
    public static void main(String[] args) {
        Level w = Level.WARNING;
        System.out.println(w.getName());
        System.out.println(w.intValue());
        System.out.println(w == Level.WARNING ? "level-singleton" : "diff");
        System.out.println(Level.SEVERE.intValue() > Level.INFO.intValue() ? "level-order" : "bad");
    }
}