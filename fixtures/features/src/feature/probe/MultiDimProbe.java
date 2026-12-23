package feature.probe;

/** Entry root for `multianewarray` / nested `new` (not called from `feature.Main`). */
public final class MultiDimProbe {
    public static void main(String[] args) {
        int[][] grid = new int[2][3];
        System.out.println("probe:md " + grid.length + "x" + grid[0].length);
        int[][][] cube = new int[1][2][2];
        System.out.println("probe:md3 " + cube[0].length);
        int[][][] deep = new int[2][3][4];
        deep[1][2][3] = 8;
        char[][] chars = new char[2][];
        chars[0] = new char[] {'x', 'y'};
        System.out.println("probe:md-deep " + deep[1][2][3] + chars[0][1]);
    }
}