import java.util.ArrayList;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.TreeMap;
import java.util.stream.Collectors;

// Startup of a small program that touches common JDK areas (collections,
// streams, lambdas, String.format, exceptions). Usage: StartupMix
public class StartupMix {
    record Item(String name, int qty) {}

    public static void main(String[] args) {
        List<Item> items = new ArrayList<>();
        for (int i = 0; i < 100; i++) items.add(new Item("item" + i, i % 7));
        Map<Integer, List<String>> byQty = items.stream()
                .filter(it -> it.qty() > 2)
                .collect(Collectors.groupingBy(Item::qty, TreeMap::new, Collectors.mapping(Item::name, Collectors.toList())));
        Map<String, Integer> counts = new HashMap<>();
        for (Item it : items) counts.merge(it.name().substring(0, 5), 1, Integer::sum);
        int parsed;
        try {
            parsed = Integer.parseInt("not a number");
        } catch (NumberFormatException e) {
            parsed = -1;
        }
        System.out.println(String.format("groups=%d first=%s counts=%d parsed=%d", byQty.size(),
                byQty.values().iterator().next().get(0), counts.size(), parsed));
    }
}
