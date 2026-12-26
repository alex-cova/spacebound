import java.io.IOException;
import java.net.InetAddress;
import java.net.InetSocketAddress;
import java.net.StandardSocketOptions;
import java.nio.ByteBuffer;
import java.nio.channels.AlreadyConnectedException;
import java.nio.channels.ClosedChannelException;
import java.nio.channels.DatagramChannel;
import java.nio.channels.IllegalBlockingModeException;
import java.nio.channels.NotYetConnectedException;
import java.nio.channels.Pipe;
import java.nio.channels.SelectionKey;
import java.nio.channels.Selector;
import java.nio.channels.ServerSocketChannel;
import java.nio.channels.SocketChannel;
import java.nio.charset.StandardCharsets;
import java.util.Iterator;
import java.util.concurrent.atomic.AtomicInteger;

/** Channels of sockets, pipes and datagrams, blocking and with a selector. */
public class Channels {
    interface Step { Object run() throws Exception; }

    static void show(String name, Step step) {
        try {
            System.out.println(name + ": " + step.run());
        } catch (Exception e) {
            System.out.println(name + ": " + e.getClass().getSimpleName());
        }
    }

    static ByteBuffer bytes(String text) {
        return ByteBuffer.wrap(text.getBytes(StandardCharsets.UTF_8));
    }

    static String read(SocketChannel channel, ByteBuffer into) throws IOException {
        into.clear();
        int count = channel.read(into);
        return count + " " + StandardCharsets.UTF_8.decode(into.flip());
    }

    static final InetSocketAddress ANY = new InetSocketAddress(InetAddress.getLoopbackAddress(), 0);

    static void blocking() throws Exception {
        try (ServerSocketChannel server = ServerSocketChannel.open()) {
            show("not bound", server::getLocalAddress);
            server.bind(ANY);
            Thread echo = new Thread(() -> {
                try (SocketChannel one = server.accept()) {
                    ByteBuffer direct = ByteBuffer.allocateDirect(64);
                    while (one.read(direct) >= 0) {
                        direct.flip();
                        while (direct.hasRemaining()) one.write(direct);
                        direct.clear();
                    }
                } catch (IOException e) {
                    System.out.println("echo: " + e);
                }
            });
            echo.start();
            try (SocketChannel client = SocketChannel.open(server.getLocalAddress())) {
                System.out.println(client.isConnected() + " " + client.isBlocking() + " " + client.isOpen() + " "
                        + client.getRemoteAddress().equals(server.getLocalAddress()));
                client.setOption(StandardSocketOptions.TCP_NODELAY, true);
                System.out.println(client.getOption(StandardSocketOptions.TCP_NODELAY));
                ByteBuffer in = ByteBuffer.allocate(64);
                System.out.println(client.write(bytes("héllo")) + " " + read(client, in));
                long gathered = client.write(new ByteBuffer[] {bytes("ab"), bytes(""), bytes("cde")});
                ByteBuffer one = ByteBuffer.allocate(2), two = ByteBuffer.allocateDirect(3);
                long scattered = 0;
                while (scattered < gathered) scattered += client.read(new ByteBuffer[] {one, two});
                System.out.println(gathered + " " + scattered + " " + new String(one.array()) + " " + (char) two.get(2));
                show("connect again", () -> client.connect(server.getLocalAddress()));
                client.shutdownOutput();
                System.out.println("end " + client.read(in.clear()));
                show("write after shutdown", () -> client.write(bytes("x")));
            }
            echo.join();
            show("not connected", () -> SocketChannel.open().write(bytes("x")));
            server.close();
            show("closed", server::accept);
        }
    }

    static void selecting() throws Exception {
        try (Selector selector = Selector.open(); ServerSocketChannel server = ServerSocketChannel.open()) {
            server.bind(ANY).configureBlocking(false);
            System.out.println("nothing to accept " + server.accept());
            SelectionKey accepting = server.register(selector, SelectionKey.OP_ACCEPT, "server");
            System.out.println(selector.selectNow() + " " + selector.keys().size() + " " + accepting.interestOps()
                    + " " + accepting.attachment() + " " + server.validOps());
            show("blocking mode", () -> { server.configureBlocking(true); return "?"; });
            Thread[] clients = new Thread[3];
            AtomicInteger good = new AtomicInteger();
            for (int i = 0; i < clients.length; i++) {
                String text = "client " + i;
                clients[i] = new Thread(() -> {
                    try (SocketChannel channel = SocketChannel.open(server.getLocalAddress())) {
                        channel.write(bytes(text));
                        ByteBuffer in = ByteBuffer.allocate(64);
                        if (read(channel, in).equals("8 " + text.toUpperCase())) good.incrementAndGet();
                    } catch (IOException e) {
                        System.out.println("client: " + e);
                    }
                });
                clients[i].start();
            }
            int answered = 0;
            while (answered < clients.length) {
                selector.select();
                for (Iterator<SelectionKey> it = selector.selectedKeys().iterator(); it.hasNext();) {
                    SelectionKey key = it.next();
                    it.remove();
                    if (key.isAcceptable()) {
                        SocketChannel channel = server.accept();
                        channel.configureBlocking(false);
                        channel.register(selector, SelectionKey.OP_READ, ByteBuffer.allocate(64));
                    } else if (key.isReadable()) {
                        SocketChannel channel = (SocketChannel) key.channel();
                        ByteBuffer in = (ByteBuffer) key.attachment();
                        if (channel.read(in) < 0) {
                            channel.close();
                            continue;
                        }
                        String text = StandardCharsets.UTF_8.decode(in.flip()).toString();
                        in.clear();
                        key.attach(bytes(text.toUpperCase()));
                        key.interestOps(SelectionKey.OP_WRITE);
                    } else if (key.isWritable()) {
                        ((SocketChannel) key.channel()).write((ByteBuffer) key.attachment());
                        key.cancel();
                        key.channel().close();
                        answered++;
                    }
                }
            }
            for (Thread client : clients) client.join();
            System.out.println("good " + good);
            Thread waker = new Thread(() -> {
                try {
                    Thread.sleep(30);
                } catch (InterruptedException e) {
                    return;
                }
                selector.wakeup();
            });
            waker.start();
            System.out.println("woken " + selector.select() + " " + selector.isOpen());
            long start = System.nanoTime();
            System.out.println("waited " + selector.select(40) + " " + ((System.nanoTime() - start) / 1_000_000 >= 39));
        }
    }

    static void pipes() throws Exception {
        Pipe pipe = Pipe.open();
        try (Pipe.SourceChannel source = pipe.source(); Pipe.SinkChannel sink = pipe.sink()) {
            source.configureBlocking(false);
            ByteBuffer in = ByteBuffer.allocate(16);
            System.out.println("empty pipe " + source.read(in));
            System.out.println(sink.write(bytes("pipe")) + " " + source.read(in) + " " + new String(in.array(), 0, 4));
            sink.close();
            System.out.println("end " + source.read(in.clear()));
        }
    }

    static void datagrams() throws Exception {
        try (DatagramChannel a = DatagramChannel.open(); DatagramChannel b = DatagramChannel.open()) {
            a.bind(ANY);
            b.bind(ANY);
            System.out.println("sent " + a.send(bytes("datagram"), b.getLocalAddress()));
            ByteBuffer in = ByteBuffer.allocate(32);
            System.out.println(b.receive(in).equals(a.getLocalAddress()) + " " + new String(in.array(), 0, in.position()));
            b.configureBlocking(false);
            System.out.println("nothing " + b.receive(in.clear()));
            show("not connected", () -> a.write(bytes("x")));
            a.connect(b.getLocalAddress());
            System.out.println(a.isConnected() + " " + a.write(bytes("more")));
            a.disconnect();
            System.out.println(a.isConnected());
        }
    }

    public static void main(String[] args) throws Exception {
        blocking();
        selecting();
        pipes();
        datagrams();
    }
}
