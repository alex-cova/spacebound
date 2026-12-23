package feature.probe;

/** Many locals in one method to force `wide` bytecode forms. */
public final class WideLocalsProbe {
    public static void main(String[] args) {
        System.out.println("probe:wide " + sumLocals());
    }

    @SuppressWarnings("unused")
    static int sumLocals() {
        int v0 = 0;
        int v1 = 1;
        int v2 = 2;
        int v3 = 3;
        int v4 = 4;
        int v5 = 5;
        int v6 = 6;
        int v7 = 7;
        int v8 = 8;
        int v9 = 9;
        int v10 = 10;
        int v11 = 11;
        int v12 = 12;
        int v13 = 13;
        int v14 = 14;
        int v15 = 15;
        int v16 = 16;
        int v17 = 17;
        int v18 = 18;
        int v19 = 19;
        int v20 = 20;
        int v21 = 21;
        int v22 = 22;
        int v23 = 23;
        int v24 = 24;
        int v25 = 25;
        int v26 = 26;
        int v27 = 27;
        int v28 = 28;
        int v29 = 29;
        int v30 = 30;
        long w0 = 100L;
        long w1 = 101L;
        long w2 = 102L;
        return v0
                + v1
                + v2
                + v3
                + v4
                + v5
                + v6
                + v7
                + v8
                + v9
                + v10
                + v11
                + v12
                + v13
                + v14
                + v15
                + v16
                + v17
                + v18
                + v19
                + v20
                + v21
                + v22
                + v23
                + v24
                + v25
                + v26
                + v27
                + v28
                + v29
                + v30
                + (int) (w0 + w1 + w2);
    }
}