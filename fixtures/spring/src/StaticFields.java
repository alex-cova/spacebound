/** Static fields that only another class uses. */
public class StaticFields {
    public static void main(String[] args) {
        System.out.println(
                Holder.count + " " + Holder.total + " " + Holder.name + " " + Holder.flag);
        Holder.count = 3;
        Holder.total += 4;
        Holder.name = "set";
        System.gc();
        System.out.println(
                Holder.count + " " + Holder.total + " " + Holder.name + " " + Holder.flag);
    }

    static class Holder {
        static int count;
        static long total;
        static String name;
        static boolean flag;
    }
}
