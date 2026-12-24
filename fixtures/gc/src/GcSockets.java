import java.io.InputStream;
import java.io.OutputStream;
import java.net.InetSocketAddress;
import java.net.ServerSocket;
import java.net.Socket;

/** Collections while threads block in accept, connect, and read. */
public class GcSockets {
    static class Client implements Runnable {
        final int port;
        int got = -2;
        Client(int port) {
            this.port = port;
        }
        public void run() {
            try {
                Socket socket = new Socket();
                socket.connect(new InetSocketAddress("127.0.0.1", port), 0);
                InputStream in = socket.getInputStream();
                got = in.read();
                OutputStream out = socket.getOutputStream();
                out.write(got + 1);
                socket.close();
            } catch (Exception e) {
                got = -3;
            }
        }
    }

    static class Collector implements Runnable {
        public void run() {
            for (int i = 0; i < 20; i++) {
                System.gc();
            }
        }
    }

    public static void main(String[] args) throws Exception {
        ServerSocket server = new ServerSocket(0);
        // The accepting thread blocks here while another one collects.
        Thread collector = new Thread(new Collector());
        collector.start();
        Client client = new Client(server.getLocalPort());
        Thread t = new Thread(client);
        t.start();
        Socket peer = server.accept();
        Thread.sleep(20L);
        System.gc(); // the client is blocked in read
        peer.getOutputStream().write(41);
        int back = peer.getInputStream().read();
        t.join();
        collector.join();
        peer.close();
        server.close();
        System.out.println("client " + client.got + " server " + back);
    }
}
