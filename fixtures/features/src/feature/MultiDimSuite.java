package feature;

/** Multi-dimensional and jagged arrays: `new`, store, load, `length`, loops. */
final class MultiDimSuite {
    static void run() {
        int[][] grid = new int[2][3];
        grid[0][1] = 4;
        grid[1][2] = 9;
        System.out.println("md:2d " + (grid[0][1] + grid[1][2]));
        System.out.println("md:len " + (grid.length + grid[0].length));

        int[][][] cube = new int[2][2][2];
        cube[1][0][1] = 5;
        System.out.println("md:3d " + cube[1][0][1]);

        int[][][] block = new int[1][2][3];
        block[0][1][2] = 7;
        System.out.println("md:new " + block[0][1][2]);

        int[][] jagged = new int[3][];
        jagged[0] = new int[] {1, 2};
        jagged[1] = new int[] {3};
        jagged[2] = new int[] {4, 5, 6};
        System.out.println("md:jag " + (jagged[0][1] + jagged[2].length));

        String[][] table = new String[2][2];
        table[0][0] = "a";
        table[1][1] = "z";
        System.out.println("md:ref " + (table[0][0].length() + table[1][1].length()));

        boolean[][] flags = {{true, false}, {false, true}};
        System.out.println("md:bool " + (flags[0][0] & flags[1][1] ? 1 : 0));

        int sum = 0;
        for (int[] row : grid) {
            for (int cell : row) {
                sum += cell;
            }
        }
        System.out.println("md:sum " + sum);

        int[][] copy = new int[grid.length][];
        for (int i = 0; i < grid.length; i++) {
            copy[i] = grid[i].clone();
        }
        System.out.println("md:clone " + (copy[1][2] + (copy[0] == grid[0] ? 0 : 1)));
    }
}