package sealedpkg;

/** What the manifest of a jar says about sealing. */
public class Sealing {
    public static void main(String[] args) {
        System.out.println(Sealing.class.getPackage().isSealed() + " " + String.class.getPackage().isSealed());
    }
}
