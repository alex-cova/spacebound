import java.net.http.HttpClient;

public class UsesHttpClient {
    public static void main(String[] args) {
        System.out.println("start");
        HttpClient client = HttpClient.newHttpClient();
        System.out.println(client.version());
    }
}
