public class NpeText {
    interface Op { void run() throws Exception; }
    static void t(String name, Op op) {
        try { op.run(); System.out.println(name + " = ok"); }
        catch (Exception e) { System.out.println(name + " = " + e.getClass().getSimpleName() + ": " + e.getMessage()); }
    }
    public static void main(String[] args) {
        StringBuilder sb = new StringBuilder("x");
        StringBuffer sf = new StringBuffer("x");
        char[] chars = args.length > 0 ? new char[1] : null;
        byte[] bytes = args.length > 0 ? new byte[1] : null;
        String text = args.length > 0 ? "a" : null;
        CharSequence[] parts = args.length > 0 ? new CharSequence[0] : null;
        t("sb.append(char[])", () -> sb.append(chars));
        t("sf.append(char[])", () -> sf.append(chars));
        t("sb.append(char[],int,int)", () -> sb.append(chars, 0, 1));
        t("sb.insert(int,char[])", () -> sb.insert(0, chars));
        t("sb.indexOf", () -> sb.indexOf(text));
        t("sb.indexOf from", () -> sb.indexOf(text, 0));
        t("sb.lastIndexOf", () -> sb.lastIndexOf(text));
        t("new String(byte[])", () -> new String(bytes));
        t("new String(char[])", () -> new String(chars));
        t("join delimiter", () -> String.join(text, "a"));
        t("join parts", () -> String.join(",", parts));
    }
}
