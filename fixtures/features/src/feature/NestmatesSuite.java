package feature;

/** Nestmate `private` calls from static nested, inner, and outer helpers. */
final class NestmatesSuite {
    static void run() {
        NestHost.run();
    }
}

final class NestHost {
    private final int seed;

    private NestHost(int seed) {
        this.seed = seed;
    }

    private static int core() {
        return 6;
    }

    private int tick() {
        return seed + 1;
    }

    static final class StaticNest {
        private StaticNest() {}

        static int touch() {
            return core() + 1;
        }
    }

    final class Inner {
        int pulse() {
            return tick() + core();
        }
    }

    private static int reveal(NestHost host) {
        return host.new Inner().pulse() + core();
    }

    static void run() {
        NestHost host = new NestHost(10);
        System.out.println("nm:static " + StaticNest.touch());
        System.out.println("nm:inner " + host.new Inner().pulse());
        System.out.println("nm:outer " + reveal(host));
    }
}