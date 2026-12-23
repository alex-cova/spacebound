import java.net.ServerSocket;
import java.net.Socket;

public class ServerPort {
    public static void main(String[] args) throws Exception {
        try (ServerSocket ss = new ServerSocket(0)) {
            int port = ss.getLocalPort();
            System.out.println("portPositive=" + (port > 0));
            System.out.println("requestedZero=true");
            try (Socket s = new Socket("127.0.0.1", port)) {
                System.out.println("connected=" + s.isConnected());
                System.out.println("clientPortMatch=" + (s.getPort() == port));
            }
        }
        try (ServerSocket ss = new ServerSocket(18080)) {
            System.out.println("fixedPort=" + ss.getLocalPort());
        }
    }
}
