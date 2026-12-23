package feature;

/** Inheritance, `super`, abstract classes, interface default/static/private methods. */
final class OopSuite {
    abstract static class Animal {
        abstract String cry();

        String label() {
            return "animal";
        }
    }

    static final class Dog extends Animal {
        @Override
        String cry() {
            return "woof";
        }

        @Override
        String label() {
            return super.label() + ":dog";
        }
    }

    interface Chan {
        private static int bump(int n) {
            return n + 1;
        }

        static int twice(int n) {
            return bump(n) + n;
        }

        default int id() {
            return Chan.twice(1);
        }
    }

    static final class Sink implements Chan {
        @Override
        public int id() {
            return 9;
        }
    }

    static void run() {
        Animal a = new Dog();
        System.out.println("oop:virt " + a.cry());
        System.out.println("oop:super " + a.label());
        Chan c = new Sink();
        System.out.println("oop:iface-def " + c.id());
        System.out.println("oop:iface-st " + Chan.twice(3));
        System.out.println("oop:final " + new Dog().cry());
    }
}