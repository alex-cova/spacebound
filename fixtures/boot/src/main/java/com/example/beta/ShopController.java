package com.example.beta;

import java.util.Collection;
import java.util.List;
import java.util.Map;
import org.springframework.http.HttpStatus;
import org.springframework.http.ResponseEntity;
import org.springframework.web.bind.annotation.ExceptionHandler;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PathVariable;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.RequestBody;
import org.springframework.web.bind.annotation.RequestParam;
import org.springframework.web.bind.annotation.ResponseStatus;
import org.springframework.web.bind.annotation.RestController;

@RestController
public class ShopController {
    record NewOrder(String customer, List<String> items) {}

    private final Greeter greeter;
    private final OrderService orders;
    private final ShopProperties shop;

    ShopController(Greeter greeter, OrderService orders, ShopProperties shop) {
        this.greeter = greeter;
        this.orders = orders;
        this.shop = shop;
    }

    @GetMapping("/greeting")
    Map<String, String> greeting(@RequestParam(defaultValue = "World") String name) {
        return Map.of("message", greeter.greet(name));
    }

    @GetMapping("/shop")
    ShopProperties shop() {
        return shop;
    }

    @PostMapping("/orders")
    @ResponseStatus(HttpStatus.CREATED)
    Order create(@RequestBody NewOrder order) {
        return orders.create(order.customer(), order.items());
    }

    @GetMapping("/orders/{id}")
    ResponseEntity<Order> order(@PathVariable long id) {
        return ResponseEntity.of(orders.find(id));
    }

    @GetMapping("/orders")
    Collection<Order> all() {
        return orders.all();
    }

    @ExceptionHandler
    @ResponseStatus(HttpStatus.BAD_REQUEST)
    Map<String, String> bad(IllegalArgumentException e) {
        return Map.of("error", e.getMessage());
    }
}
