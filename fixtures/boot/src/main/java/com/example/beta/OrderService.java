package com.example.beta;

import java.math.BigDecimal;
import java.util.Collection;
import java.util.List;
import java.util.Map;
import java.util.Optional;
import java.util.concurrent.ConcurrentSkipListMap;
import java.util.concurrent.atomic.AtomicLong;
import org.springframework.stereotype.Service;

@Service
public class OrderService {
    private final Map<Long, Order> orders = new ConcurrentSkipListMap<>();
    private final AtomicLong ids = new AtomicLong();
    private final ShopProperties shop;

    OrderService(ShopProperties shop) {
        this.shop = shop;
    }

    Order create(String customer, List<String> items) {
        if (items.size() > shop.limit()) {
            throw new IllegalArgumentException("at most " + shop.limit() + " items");
        }
        long id = ids.incrementAndGet();
        Order order = new Order(id, customer, new BigDecimal("9.95").multiply(BigDecimal.valueOf(items.size())), items);
        orders.put(id, order);
        return order;
    }

    Optional<Order> find(long id) {
        return Optional.ofNullable(orders.get(id));
    }

    Collection<Order> all() {
        return orders.values();
    }
}
