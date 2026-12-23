public class Main {
    public static void main(String[] args) {
        System.out.println(Alpha.sum(3, 4));
        Beta b = new Beta(5);
        System.out.println(b.scaled());
        System.out.println(Gamma.greet("hi"));
        System.out.println(Delta.get());
        Epsilon e = new Epsilon();
        System.out.println(e.value());
        Zeta z = new Zeta(2, 3);
        System.out.println(z.total());
    }
}
