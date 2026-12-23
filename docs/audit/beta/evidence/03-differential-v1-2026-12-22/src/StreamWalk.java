import java.util.Arrays;
import java.util.stream.Stream;

public class StreamWalk {
    public static void main(String[] args) {
        int sum = Arrays.stream(new String[] {"a", "bb"}).mapToInt(String::length).sum();
        System.out.println("sum=" + sum);
        long n = Stream.of("x", "y", "z").count();
        System.out.println("count=" + n);
        StackWalker.getInstance().walk(s -> {
            System.out.println("walked");
            return null;
        });
    }
}
