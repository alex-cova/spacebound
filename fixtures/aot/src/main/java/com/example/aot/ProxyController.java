package com.example.aot;

import java.io.IOException;
import java.util.List;
import org.springframework.aop.support.AopUtils;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PathVariable;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.RestController;

@RestController
public class ProxyController {
    private final Ledger ledger;
    private final Work work;
    private final Greeter greeter;
    private final RequestCount count;

    public ProxyController(Ledger ledger, Work work, Greeter greeter, RequestCount count) {
        this.ledger = ledger;
        this.work = work;
        this.greeter = greeter;
        this.count = count;
    }

    @PostMapping("/ledger/{name}/{amount}")
    public String add(@PathVariable String name, @PathVariable int amount) {
        try {
            return ledger.add(name, amount);
        } catch (IOException | IllegalArgumentException e) {
            return e.getClass().getSimpleName() + ": " + e.getMessage();
        }
    }

    @GetMapping("/ledger")
    public List<String> entries() {
        return ledger.entries();
    }

    @GetMapping("/cached/{number}")
    public String cached(@PathVariable int number) {
        return work.square(number);
    }

    @GetMapping("/async/{name}")
    public String async(@PathVariable String name) {
        return work.elsewhere(name).join();
    }

    @GetMapping("/traced/{name}")
    public String traced(@PathVariable String name) {
        return greeter.twice(name) + " | " + greeter.greet(name) + " | proxy " + AopUtils.isAopProxy(greeter);
    }

    @GetMapping("/scoped")
    public List<Integer> scoped() {
        return List.of(count.next(), count.next());
    }
}
