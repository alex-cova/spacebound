import java.util.ArrayList;
import java.util.Collections;
import java.util.Enumeration;
import java.util.List;
import javax.swing.tree.TreeNode;
import mail.AnnotatedCalls;
import mail.Carrier;
import mail.Office;
import mail.PassedNames;

/**
 * What a library calls by reflection, which no code names: a class that a file beside another one names, methods with
 * annotations, and methods found by a name that is passed on. Also an interface of the module {@code java.desktop}.
 */
public class LibraryCalls {
    static class Part implements TreeNode {
        private final List<Part> parts;
        private Part parent;

        Part(Part... parts) {
            this.parts = new ArrayList<>(List.of(parts));
            this.parts.forEach(part -> part.parent = this);
        }

        @Override public TreeNode getChildAt(int index) { return parts.get(index); }
        @Override public int getChildCount() { return parts.size(); }
        @Override public TreeNode getParent() { return parent; }
        @Override public int getIndex(TreeNode node) { return parts.indexOf(node); }
        @Override public boolean getAllowsChildren() { return true; }
        @Override public boolean isLeaf() { return parts.isEmpty(); }
        @Override public Enumeration<? extends TreeNode> children() { return Collections.enumeration(parts); }
    }

    static int count(TreeNode node) {
        int count = 1;
        for (Enumeration<? extends TreeNode> each = node.children(); each.hasMoreElements(); ) {
            count += count(each.nextElement());
        }
        return count;
    }

    public static void main(String[] args) throws Exception {
        System.out.println(Office.standard(Carrier.class).carry("a letter"));
        System.out.println(count(new Part(new Part(), new Part(new Part()))));
        AnnotatedCalls.main(args);
        PassedNames.main(args);
    }
}
