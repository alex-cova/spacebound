public class AllocDrop {
    static class Node {
        Node next;
        byte[] payload;
        Node(Node next) {
            this.next = next;
            this.payload = new byte[128];
        }
    }

    static Node fill(int n) {
        Node head = null;
        for (int i = 0; i < n; i++) head = new Node(head);
        return head;
    }

    public static void main(String[] args) {
        Node keep = fill(1000);
        for (int round = 0; round < 8; round++) {
            Node tmp = fill(100000);
            if (tmp == null) System.out.println("impossible");
        }
        System.out.println("done keep=" + (keep != null));
    }
}
