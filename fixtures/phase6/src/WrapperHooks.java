/** Primitive wrapper constants, valueOf caches, and unboxing. */
public final class WrapperHooks {
    public static void main(String[] args) {
        System.out.println(Integer.MIN_VALUE);
        System.out.println(Integer.BYTES);
        System.out.println(Long.MAX_VALUE);
        Integer a = Integer.valueOf(42);
        Integer b = Integer.valueOf(42);
        System.out.println(a == b ? "int-cache" : "int-new");
        Integer c = Integer.valueOf(500);
        Integer d = Integer.valueOf(500);
        System.out.println(c != d ? "int-uncached" : "unexpected");
        long x = Long.valueOf(9L);
        long y = Long.valueOf(9L).longValue();
        System.out.println(x == 9L && y == 9L ? "long-ok" : "long-fail");
        System.out.println(Character.valueOf('A').charValue() == 'A' ? "char-ok" : "char-fail");
    }
}