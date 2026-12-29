import javax.xml.parsers.DocumentBuilderFactory;

public class UsesXml {
    public static void main(String[] args) throws Exception {
        System.out.println(DocumentBuilderFactory.newInstance().getClass().getName() != null);
    }
}
