/// Unused long and int results. javac emits pop2 for the long.
public class Pop2 {
    static long id(long v) {
        return v + 1;
    }

    static int pair(int a, int b) {
        return a + b;
    }

    public static void main(String[] args) {
        id(5L);
        pair(3, 4);
        System.out.println(id(7L));
        System.out.println(pair(1, 2));
    }
}
