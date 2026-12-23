public class SbWide {
    public static void main(String[] args) {
        StringBuilder one = new StringBuilder().append(new char[] {(char) 0x03A9});
        System.out.println(one.length());
        System.out.println((int) one.charAt(0));
        StringBuilder sb = new StringBuilder("ab");
        sb.append(new char[] {'A', (char) 0x03A9}, 0, 2);
        System.out.println(sb.length());
        System.out.println((int) sb.charAt(3));
        System.out.println(sb.toString().hashCode());
    }
}
