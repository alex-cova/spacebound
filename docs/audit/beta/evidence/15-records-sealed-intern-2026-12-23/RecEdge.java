public class RecEdge {
    record Empty() {}
    record Person(String name, int age) {
        Person { if (age < 0) age = 0; }
    }
    record Wrap(Person p, String tag) {}
    public static void main(String[] args) {
        System.out.println("empty=" + new Empty() + " hc=" + new Empty().hashCode() + " eq=" + new Empty().equals(new Empty()));
        Person a = new Person("Ann", 30);
        Person b = new Person("Ann", 30);
        Person neg = new Person("Bo", -5);
        System.out.println("a=" + a + " hc=" + a.hashCode() + " eq=" + a.equals(b) + " ne=" + a.equals(new Person("Ann", 31)));
        System.out.println("neg=" + neg + " null-eq=" + a.equals(null) + " str-eq=" + a.equals("x"));
        Wrap w = new Wrap(a, null);
        System.out.println("w=" + w + " hc=" + w.hashCode() + " weq=" + w.equals(new Wrap(new Person("Ann", 30), null)));
        Object o = new Person("Zed", 1);
        System.out.println("obj-concat=" + o + " obj-eq=" + o.equals(new Person("Zed", 1)));
        System.out.println("phc=" + new Person("Ann", 30).hashCode());
    }
}
