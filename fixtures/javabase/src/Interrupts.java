import java.net.InetSocketAddress;
import java.nio.ByteBuffer;
import java.nio.channels.Channel;
import java.nio.channels.DatagramChannel;
import java.nio.channels.Pipe;
import java.nio.channels.Selector;
import java.nio.channels.ServerSocketChannel;
import java.nio.channels.SocketChannel;

/** An interrupt closes the channel that a thread is blocked on, or wakes its selector. */
public class Interrupts {
    interface Operation {
        void run() throws Exception;
    }

    static void interrupt(String name, Channel channel, boolean before, Operation operation) throws Exception {
        Thread thread = new Thread(() -> {
            if (before) {
                Thread.currentThread().interrupt();
            }
            try {
                operation.run();
                System.out.println(name + " returned " + Thread.currentThread().isInterrupted());
            } catch (Exception e) {
                System.out.println(name + " " + e.getClass().getName() + " " + Thread.currentThread().isInterrupted());
            }
        });
        thread.setDaemon(true);
        thread.start();
        if (!before) {
            Thread.sleep(300);
            thread.interrupt();
        }
        thread.join(5000);
        System.out.println(name + " alive=" + thread.isAlive() + " open=" + (channel == null || channel.isOpen()));
    }

    public static void main(String[] args) throws Exception {
        for (boolean before : new boolean[] {false, true}) {
            ServerSocketChannel server = ServerSocketChannel.open().bind(new InetSocketAddress("127.0.0.1", 0));
            SocketChannel client = SocketChannel.open(server.getLocalAddress());
            interrupt("read", client, before, () -> client.read(ByteBuffer.allocate(1)));
            interrupt("accept", server, before, () -> {
                server.accept();
                server.accept();
            });
            DatagramChannel datagram = DatagramChannel.open().bind(new InetSocketAddress("127.0.0.1", 0));
            interrupt("receive", datagram, before, () -> datagram.receive(ByteBuffer.allocate(1)));
            Pipe pipe = Pipe.open();
            interrupt("pipe", pipe.source(), before, () -> pipe.source().read(ByteBuffer.allocate(1)));
            Selector selector = Selector.open();
            interrupt("select", null, before, () -> selector.select());
            System.out.println(selector.isOpen());
        }
    }
}
