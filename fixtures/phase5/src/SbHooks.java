public class SbHooks {
    public static void main(String[] args) {
        StringBuilder sb = new StringBuilder(4);
        sb.append("ab");
        sb.append(new char[] {'A', (char) 0xE9});
        System.out.println(sb.length());
        System.out.println((int) sb.charAt(0));
        System.out.println((int) sb.charAt(2));
        System.out.println((int) sb.charAt(3));

        StringBuilder ranged = new StringBuilder();
        ranged.append("ab");
        ranged.append((CharSequence) null, 0, 4);
        System.out.println(ranged.toString());
        System.out.println(new StringBuilder().append((CharSequence) "xyz", 1, 3).toString());
        Appendable rangedIface = new StringBuilder();
        try {
            rangedIface.append("Index %s out", 0, 6);
        } catch (java.io.IOException e) {
            System.out.println(e.getMessage());
        }
        System.out.println(((StringBuilder) rangedIface).toString());

        try {
            new StringBuilder().append("z", 2, 1);
            System.out.println("missing");
        } catch (IndexOutOfBoundsException e) {
            System.out.println(e);
        }
        try {
            new StringBuilder(-1);
            System.out.println("missing");
        } catch (NegativeArraySizeException e) {
            System.out.println(e.getMessage());
        }

        CharSequence text = "abcd";
        System.out.println(text.subSequence(1, 3));
        CharSequence builder = new StringBuilder("wxyz");
        System.out.println(builder.subSequence(1, 4));
        try {
            text.subSequence(3, 1);
            System.out.println("missing");
        } catch (StringIndexOutOfBoundsException e) {
            System.out.println(e.getMessage());
        }
        try {
            builder.subSequence(4, 1);
            System.out.println("missing");
        } catch (StringIndexOutOfBoundsException e) {
            System.out.println(e.getMessage());
        }

        char[] chars = {'A', 'B', 'C', 'D'};
        StringBuilder slice = new StringBuilder("xy");
        slice.append(chars, 1, 2);
        System.out.println(slice.toString());
        slice.append(chars, 0, 0);
        System.out.println(slice.length());
        StringBuilder empty = new StringBuilder();
        empty.append(chars, 4, 0);
        System.out.println(empty.length());
        try {
            new StringBuilder().append(chars, -1, 1);
            System.out.println("missing");
        } catch (IndexOutOfBoundsException e) {
            System.out.println(e);
        }
        try {
            new StringBuilder().append(chars, 2, 5);
            System.out.println("missing");
        } catch (IndexOutOfBoundsException e) {
            System.out.println(e);
        }
        try {
            new StringBuilder().append(chars, 3, -1);
            System.out.println("missing");
        } catch (IndexOutOfBoundsException e) {
            System.out.println(e);
        }
        StringBuilder lat = new StringBuilder("ab");
        lat.append(new char[] {'A', (char) 0xE9}, 1, 1);
        System.out.println(lat.length());
        System.out.println((int) lat.charAt(2));
        StringBuilder keep = new StringBuilder("q");
        keep.append(new char[] {(char) 0x03A9, 'Z'}, 1, 1);
        System.out.println(keep.toString());

        CharSequence text2 = "ab";
        System.out.println(text2.toString());
        CharSequence built = new StringBuilder("cd");
        System.out.println(built.toString());

        StringBuilder sized = new StringBuilder("abcd");
        sized.setLength(2);
        System.out.println(sized.toString());
        sized.setLength(4);
        System.out.println(sized.length());
        System.out.println((int) sized.charAt(2));
        sized.setCharAt(0, 'Z');
        System.out.println(sized.length());
        System.out.println((int) sized.charAt(0));
        System.out.println((int) sized.charAt(1));
        System.out.println((int) sized.charAt(2));
        System.out.println((int) sized.charAt(3));
        try {
            new StringBuilder("ab").setLength(-1);
            System.out.println("missing");
        } catch (StringIndexOutOfBoundsException e) {
            System.out.println(e.getMessage());
        }
        try {
            new StringBuilder("ab").setCharAt(5, 'Q');
            System.out.println("missing");
        } catch (StringIndexOutOfBoundsException e) {
            System.out.println(e.getMessage());
        }
    }
}
