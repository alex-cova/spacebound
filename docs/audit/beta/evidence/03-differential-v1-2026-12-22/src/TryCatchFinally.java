public class TryCatchFinally {
    public static void main(String[] args) {
        System.out.println("ok=" + tcf(false));
        System.out.println("fail=" + tcf(true));
        try {
            String s = null;
            s.length();
        } catch (NullPointerException e) {
            System.out.println("npe");
        } finally {
            System.out.println("finally-npe");
        }
    }

    static String tcf(boolean fail) {
        StringBuilder sb = new StringBuilder();
        try {
            sb.append("t");
            if (fail) {
                throw new IllegalStateException("x");
            }
            sb.append("ok");
        } catch (IllegalStateException e) {
            sb.append("c");
        } finally {
            sb.append("f");
        }
        return sb.toString();
    }
}
