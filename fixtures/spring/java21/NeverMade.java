/** Calls on objects of classes that nothing makes. */
public class NeverMade {
    static class Above {
        String text() {
            return "above";
        }
    }

    static class Parent extends Above {
        int number() {
            return 5;
        }
    }

    static class Child extends Parent {}

    static Child child;

    private static void attempt(Runnable task) {
        try {
            task.run();
            System.out.println("ran");
        } catch (NullPointerException e) {
            System.out.println(e.getMessage());
        }
    }

    public static void main(String[] args) {
        attempt(() -> System.out.println(child.number()));
        attempt(() -> System.out.println(child.text()));
        attempt(() -> System.out.println(child.hashCode()));
    }
}
