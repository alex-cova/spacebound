public class NewInteger {
    public static void main(String[] args) {
        Integer boxed = Integer.valueOf(1);
        System.out.println("valueOf=" + boxed + " eq=" + (boxed == Integer.valueOf(1)));
        @SuppressWarnings("removal")
        Integer neu = new Integer(1);
        System.out.println("new=" + neu + " eqVal=" + neu.equals(boxed) + " ident=" + (neu == boxed));
        System.out.println("new127=" + new Integer(127) + " cache=" + (new Integer(127) == Integer.valueOf(127)));
    }
}
