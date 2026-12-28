package mail;

public class Pigeon implements Carrier {
    @Override public String carry(String text) { return "a pigeon carries " + text; }
}
