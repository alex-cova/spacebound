package feature;

/** Concatenation, `StringBuilder`, text blocks, `instanceof` + cast. */
final class StringsSuite {
    static void run() {
        String a = "hel";
        String b = "lo";
        System.out.println("str:concat " + (a + ", " + b + "!"));
        StringBuilder sb = new StringBuilder("n=");
        sb.append(7).append(true);
        System.out.println("str:sb " + sb);
        String block =
                """
                two
                lines""";
        System.out.println("str:block " + block.length());
        Object o = "z";
        System.out.println("str:inst " + (o instanceof String ? 1 : 0));
        System.out.println("str:cast " + ((String) o).length());
    }
}