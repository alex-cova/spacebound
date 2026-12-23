public class AllocGrow {
    static class Node {
        Node next;
        byte[] payload;
        Node(Node next) {
            this.next = next;
            this.payload = new byte[64];
        }
    }

    public static void main(String[] args) {
        int n = 200000;
        if (args.length > 0 && args[0].equals("1000")) n = 1000;
        if (args.length > 0 && args[0].equals("50000")) n = 50000;
        Node head = null;
        for (int i = 0; i < n; i++) {
            head = new Node(head);
        }
        Node a = new Node(null);
        Node b = new Node(a);
        a.next = b;
        System.out.println("allocated=" + n);
        System.out.println("cycle=" + (a.next.next == a));
        if (head != null) {
            System.out.println("headNonNull=true");
        }
    }
}
