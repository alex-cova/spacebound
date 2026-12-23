public class NewIntegerOnly {
    public static void main(String[] args) {
        Integer boxed = Integer.valueOf(1);
        System.out.println("valueOf=" + boxed);
        Integer neu = new Integer(1);
        System.out.println("new=" + neu);
        System.out.println("eq=" + neu.equals(boxed));
        System.out.println("ident=" + (neu == boxed));
    }
}
