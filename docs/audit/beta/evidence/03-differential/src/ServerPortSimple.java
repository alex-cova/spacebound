import java.net.ServerSocket;

public class ServerPortSimple {
    public static void main(String[] args) throws Exception {
        ServerSocket ss = new ServerSocket(18081);
        System.out.println("local=" + ss.getLocalPort());
        ss.close();
        ServerSocket z = new ServerSocket(0);
        System.out.println("zeroPort=" + z.getLocalPort());
        z.close();
    }
}
