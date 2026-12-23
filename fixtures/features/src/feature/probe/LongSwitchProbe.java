package feature.probe;

/** Large `switch` on `int` to stress `tableswitch` / `lookupswitch` layout. */
public final class LongSwitchProbe {
    public static void main(String[] args) {
        System.out.println("probe:sw " + pick(17) + pick(-200));
    }

    static int pick(int k) {
        return switch (k) {
            case 0 -> 0;
            case 1 -> 1;
            case 2 -> 2;
            case 3 -> 3;
            case 4 -> 4;
            case 5 -> 5;
            case 6 -> 6;
            case 7 -> 7;
            case 8 -> 8;
            case 9 -> 9;
            case 10 -> 10;
            case 11 -> 11;
            case 12 -> 12;
            case 13 -> 13;
            case 14 -> 14;
            case 15 -> 15;
            case 16 -> 16;
            case 17 -> 17;
            case 100 -> 100;
            case 200 -> 200;
            case -200 -> -2;
            default -> -1;
        };
    }
}