package a;

import shared.Pricing;

public class Main {
    public static void main(String[] args) {
        int total = Pricing.total(7, 3);
        System.out.println(Pricing.label("tea") + " " + total);
    }
}
