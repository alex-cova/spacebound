public class IntValueOf {
    public static void main(String[] args) {
        System.out.println("i=" + Integer.valueOf(12));
        System.out.println("eq=" + Integer.valueOf(127).equals(Integer.valueOf(127)));
        System.out.println("cache=" + (Integer.valueOf(127) == Integer.valueOf(127)));
        System.out.println("big=" + (Integer.valueOf(128) == Integer.valueOf(128)));
        System.out.println("iv=" + Integer.valueOf(9).intValue());
    }
}
