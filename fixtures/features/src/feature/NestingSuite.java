package feature;

/** Static nested, inner, local, and anonymous classes; `Class.getSimpleName`. */
final class NestingSuite {
    static class Outer {
        int x = 1;

        static class Nested {
            int y() {
                return 2;
            }
        }

        class Inner {
            int sum() {
                return x + 1;
            }
        }
    }

    static void run() {
        System.out.println("nest:static " + new Outer.Nested().y());
        Outer o = new Outer();
        System.out.println("nest:inner " + o.new Inner().sum());
        class Local {
            int v() {
                return 3;
            }
        }
        System.out.println("nest:local " + new Local().v());
        Object anon = new Object() {
            int v() {
                return 4;
            }
        };
        System.out.println("nest:anon " + anon.getClass().getSimpleName().length());
        System.out.println("nest:lit " + Outer.Nested.class.getSimpleName());
    }
}