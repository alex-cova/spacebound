package b;

import shared.Pricing;

public class Main {
    public static void main(String[] args) {
        int total = Pricing.total(2, 5);
        System.out.println(Pricing.label("bread") + " " + total);
    }
}
