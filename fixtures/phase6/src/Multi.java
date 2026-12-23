public class Multi {
    public static void main(String[] args) {
        f();
        g();
    }

    // fconst_0 and fconst_1 compile. These two methods each allocate a
    // multidimensional array so the gate still sees two codegen failures.
    static int f() {
        int[][] rows = new int[2][3];
        return rows.length;
    }

    static int g() {
        int[][] rows = new int[1][4];
        return rows.length;
    }
}
