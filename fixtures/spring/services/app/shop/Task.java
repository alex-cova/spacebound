package shop;

/** Its file has mistakes. */
public interface Task {
    String result();

    class Good implements Task {
        @Override
        public String result() {
            return "good";
        }
    }

    class Failing implements Task {
        public Failing() {
            throw new IllegalStateException("not today");
        }

        @Override
        public String result() {
            return "never";
        }
    }

    class Closed implements Task {
        private Closed() {
        }

        @Override
        public String result() {
            return "never";
        }
    }

    class Other {
    }
}
