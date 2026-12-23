public class StringValueOf {
    public static void main(String[] args) {
        System.out.println("i=" + String.valueOf(12));
        System.out.println("z=" + String.valueOf(true));
        System.out.println("c=" + String.valueOf('Q'));
        System.out.println("n=" + String.valueOf((Object) null));
        System.out.println("o=" + String.valueOf(new StringValueOf()));
    }
    public String toString() { return "SVO"; }
}
