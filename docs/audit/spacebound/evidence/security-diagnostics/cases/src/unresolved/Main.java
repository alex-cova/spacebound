public class Main {
    public static void main(String[] args) {
        System.out.println("before");
        if (args.length > 0) {
            System.out.println(Helper.greet());
        }
        System.out.println("after");
    }
}
