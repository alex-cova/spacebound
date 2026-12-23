public class Recursion {
    public static void main(String[] args) {
        System.out.println("fib=" + fib(10));
        try {
            blow(0);
        } catch (StackOverflowError e) {
            System.out.println("sof=" + e.getClass().getName());
        }
    }

    static int fib(int n) {
        if (n < 2) return n;
        return fib(n - 1) + fib(n - 2);
    }

    static int blow(int n) {
        return blow(n + 1) + 1;
    }
}
