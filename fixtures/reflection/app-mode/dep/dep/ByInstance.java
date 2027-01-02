package dep;

@Mark("instance")
public class ByInstance {
    @Mark("field") public int size = 3;

    @Mark("method") public String name(@Mark("parameter") int unused) {
        return "name";
    }
}
