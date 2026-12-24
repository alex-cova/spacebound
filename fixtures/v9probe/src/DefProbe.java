import java.lang.reflect.Method;

/** v9 `Method.isDefault` rows, over `MethProbe.WithDefault`. */
public class DefProbe {
    public static void main(String[] args) throws Exception {
        Method run = MethProbe.WithDefault.class.getDeclaredMethod("run");
        Method plain = MethProbe.WithDefault.class.getDeclaredMethod("plain");
        System.out.println("def=" + run.isDefault() + "," + plain.isDefault());
        System.out.println("defStr=" + run.toString());
    }
}
