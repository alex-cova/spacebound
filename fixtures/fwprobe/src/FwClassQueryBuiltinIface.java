public class FwClassQueryBuiltinIface {
    public static void main(String[] a) {
        // Builtin stand-in tokens carry no direct-interface metadata, and
        // unloaded supertypes cannot be named: loud, never silent.
        System.out.println(String.class.getInterfaces().length);
    }
}
