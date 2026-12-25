package shop;

import wire.Wire;

/** Nothing here calls the constructors and methods that the framework needs. */
public class App {
    interface Greeter {
        String greet(String name);
    }

    static class Polite implements Greeter {
        @Override
        public String greet(String name) {
            return "Good day, " + name;
        }
    }

    static class Welcome {
        @Wire.Wired private Greeter greeter;
        private final int number;

        Welcome(int number) {
            this.number = number;
        }

        void run() {
            System.out.println(greeter.greet("reader " + number));
        }
    }

    static class Configuration {
        @Wire.Made
        Greeter greeter() {
            return new Polite();
        }

        @Wire.Made
        private Welcome welcome() {
            return new Welcome(1);
        }
    }

    static class Second {
        @Wire.Made
        Welcome welcome() {
            return new Welcome(2);
        }
    }

    public static void main(String[] args) throws Exception {
        Wire wire = new Wire(Configuration.class);
        System.out.println(wire.get(Greeter.class).greet("you"));
        wire.get(Welcome.class).run();
        try {
            new Wire(Second.class);
        } catch (IllegalStateException e) {
            System.out.println(e.getMessage());
        }
    }
}
