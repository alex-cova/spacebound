// JVM reference for HeaderSize: keeps N objects of each HeaderSize shape live
// and sleeps, so `jmap -histo:live <pid>` can report exact bytes per instance.
// Usage: HeaderHold <N> <seconds>
public class HeaderHold {
    public static void main(String[] args) throws Exception {
        int n = args.length > 0 ? Integer.parseInt(args[0]) : 1_000_000;
        int seconds = args.length > 1 ? Integer.parseInt(args[1]) : 20;
        Object[][] all = new Object[13][];
        for (int shape = 0; shape < 13; shape++) {
            all[shape] = new Object[n];
            for (int i = 0; i < n; i++) all[shape][i] = HeaderSize.make(shape, i);
        }
        System.out.println("ready");
        Thread.sleep(seconds * 1000L);
        System.out.println(all[12][n - 1] != null);
    }
}
