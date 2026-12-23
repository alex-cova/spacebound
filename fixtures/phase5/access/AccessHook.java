public class AccessHook {
    public static void main(String[] args) {
        byte[] b = new byte[] {0x41, (byte) 0xE9};
        String s = ((jdk.internal.access.JavaLangAccess) null).uncheckedNewStringWithLatin1Bytes(b);
        System.out.println(s.length());
        System.out.println((int) s.charAt(0));
        System.out.println((int) s.charAt(1));
        try {
            ((jdk.internal.access.JavaLangAccess) null).uncheckedPutCharUTF16(new byte[] {65}, 0, 'A');
            System.out.println("missing");
        } catch (InternalError e) {
            System.out.println(e.getMessage());
        }
        try {
            ((jdk.internal.access.JavaLangAccess) null).uncheckedGetUTF16Char(new byte[] {65}, 0);
            System.out.println("missing");
        } catch (InternalError e) {
            System.out.println(e.getMessage());
        }
        String joined = ((jdk.internal.access.JavaLangAccess) null).join(
            "<", ">", "-", new String[] {"a", "b", "c"}, 2);
        System.out.println(joined);
        System.out.println(((jdk.internal.access.JavaLangAccess) null).join("<", ">", "-", new String[0], 0));
    }
}
