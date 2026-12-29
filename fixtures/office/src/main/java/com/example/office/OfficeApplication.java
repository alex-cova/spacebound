package com.example.office;

import java.net.http.HttpClient;
import java.time.Duration;
import java.util.List;
import java.util.Map;
import java.util.concurrent.CompletableFuture;
import java.util.concurrent.atomic.AtomicInteger;

import io.micrometer.core.instrument.MeterRegistry;
import jakarta.validation.constraints.Min;
import org.aspectj.lang.ProceedingJoinPoint;
import org.aspectj.lang.annotation.Around;
import org.aspectj.lang.annotation.Aspect;
import org.springframework.boot.SpringApplication;
import org.springframework.boot.autoconfigure.SpringBootApplication;
import org.springframework.boot.context.properties.ConfigurationProperties;
import org.springframework.boot.context.properties.ConfigurationPropertiesScan;
import org.springframework.cache.annotation.Cacheable;
import org.springframework.cache.annotation.EnableCaching;
import org.springframework.context.ApplicationEvent;
import org.springframework.context.ApplicationEventPublisher;
import org.springframework.context.annotation.Bean;
import org.springframework.context.event.EventListener;
import org.springframework.http.HttpStatus;
import org.springframework.http.client.JdkClientHttpRequestFactory;
import org.springframework.scheduling.annotation.Async;
import org.springframework.scheduling.annotation.EnableAsync;
import org.springframework.scheduling.annotation.EnableScheduling;
import org.springframework.scheduling.annotation.Scheduled;
import org.springframework.security.access.prepost.PreAuthorize;
import org.springframework.security.config.Customizer;
import org.springframework.security.config.annotation.method.configuration.EnableMethodSecurity;
import org.springframework.security.config.annotation.web.builders.HttpSecurity;
import org.springframework.security.core.Authentication;
import org.springframework.security.core.userdetails.User;
import org.springframework.security.core.userdetails.UserDetailsService;
import org.springframework.security.crypto.bcrypt.BCryptPasswordEncoder;
import org.springframework.security.crypto.password.PasswordEncoder;
import org.springframework.security.provisioning.InMemoryUserDetailsManager;
import org.springframework.security.web.SecurityFilterChain;
import org.springframework.stereotype.Component;
import org.springframework.stereotype.Service;
import org.springframework.validation.annotation.Validated;
import org.springframework.web.bind.annotation.ExceptionHandler;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PathVariable;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.RequestBody;
import org.springframework.web.bind.annotation.RequestParam;
import org.springframework.web.bind.annotation.ResponseStatus;
import org.springframework.web.bind.annotation.RestController;
import org.springframework.web.client.HttpClientErrorException;
import org.springframework.web.client.RestClient;
import org.springframework.web.servlet.mvc.method.annotation.SseEmitter;

/** Security, health and metrics, a cache, aspects, events, tasks and a client. */
@SpringBootApplication
@ConfigurationPropertiesScan
@EnableCaching
@EnableAsync
@EnableScheduling
@EnableMethodSecurity
public class OfficeApplication {
    public static void main(String[] args) {
        SpringApplication.run(OfficeApplication.class, args);
    }

    @Bean
    SecurityFilterChain security(HttpSecurity http) throws Exception {
        return http.authorizeHttpRequests(requests -> requests
                        .requestMatchers("/open/**", "/error", "/actuator/health/**").permitAll()
                        .requestMatchers("/actuator/**").hasRole("ADMIN")
                        .anyRequest().authenticated())
                .httpBasic(Customizer.withDefaults())
                .csrf(csrf -> csrf.disable())
                .build();
    }

    @Bean
    PasswordEncoder encoder() {
        return new BCryptPasswordEncoder(4);
    }

    @Bean
    UserDetailsService users(PasswordEncoder encoder) {
        return new InMemoryUserDetailsManager(
                User.withUsername("ann").password(encoder.encode("one")).roles("USER").build(),
                User.withUsername("bob").password(encoder.encode("two")).roles("USER", "ADMIN").build());
    }

    @Bean
    RestClient client(RestClient.Builder builder) {
        JdkClientHttpRequestFactory factory = new JdkClientHttpRequestFactory(
                HttpClient.newBuilder().connectTimeout(Duration.ofSeconds(5)).build());
        factory.setReadTimeout(Duration.ofSeconds(5));
        return builder.requestFactory(factory).build();
    }
}

@ConfigurationProperties("office")
@Validated
record OfficeSettings(String greeting, Limits limits) {
    record Limits(@Min(1) int rooms, Duration patience) {}
}

record Room(int number, String name, List<String> tags) {}

class RoomBooked extends ApplicationEvent {
    final int number;

    RoomBooked(Object source, int number) {
        super(source);
        this.number = number;
    }
}

@Service
class Rooms {
    final AtomicInteger lookups = new AtomicInteger();
    final AtomicInteger booked = new AtomicInteger();
    final AtomicInteger ticks = new AtomicInteger();
    private final ApplicationEventPublisher events;

    Rooms(ApplicationEventPublisher events) {
        this.events = events;
    }

    @Cacheable("rooms")
    public Room find(int number) {
        lookups.incrementAndGet();
        if (number > 3) throw new IllegalArgumentException("no room " + number);
        return new Room(number, "Room " + number, List.of("quiet", "north"));
    }

    @PreAuthorize("hasRole('ADMIN') or #number < 2")
    public String book(int number) {
        events.publishEvent(new RoomBooked(this, number));
        return "booked " + number;
    }

    @Async
    public CompletableFuture<String> clean(int number) {
        return CompletableFuture.completedFuture("cleaned " + number + " on " + Thread.currentThread().getName().replaceAll("[0-9]+$", "N"));
    }

    /** A subclass that calls the aspects has fields of its own, without values. */
    public Map<String, Integer> counts() {
        return Map.of("lookups", lookups.get(), "booked", booked.get(), "ticks", ticks.get());
    }

    @EventListener
    void onBooked(RoomBooked event) {
        booked.addAndGet(event.number);
    }

    @Scheduled(fixedRate = 200)
    void tick() {
        ticks.incrementAndGet();
    }
}

@Aspect
@Component
class Timing {
    final AtomicInteger calls = new AtomicInteger();

    @Around("execution(* com.example.office.Rooms.*(..)) && args(number)")
    Object count(ProceedingJoinPoint point, int number) throws Throwable {
        calls.incrementAndGet();
        return point.proceed(new Object[] {number});
    }
}

@RestController
class OfficeController {
    private final Rooms rooms;
    private final Timing timing;
    private final OfficeSettings settings;
    private final RestClient client;
    private final MeterRegistry meters;

    OfficeController(Rooms rooms, Timing timing, OfficeSettings settings, RestClient client, MeterRegistry meters) {
        this.rooms = rooms;
        this.timing = timing;
        this.settings = settings;
        this.client = client;
        this.meters = meters;
    }

    @GetMapping("/open/settings")
    OfficeSettings settings() {
        return settings;
    }

    @GetMapping("/open/rooms/{number}")
    Room room(@PathVariable int number) {
        return rooms.find(number);
    }

    @GetMapping("/open/counts")
    Map<String, Object> counts() throws InterruptedException {
        for (int i = 0; i < 50 && rooms.counts().get("ticks") < 2; i++) Thread.sleep(100);
        Map<String, Integer> counts = rooms.counts();
        return new java.util.TreeMap<>(Map.of("lookups", counts.get("lookups"), "booked", counts.get("booked"),
                "ticks", counts.get("ticks") > 1, "calls", timing.calls.get() > 0));
    }

    @GetMapping("/me")
    Map<String, Object> me(Authentication user) {
        return new java.util.TreeMap<>(Map.of("name", user.getName(), "roles", user.getAuthorities().stream().map(Object::toString).sorted().toList()));
    }

    @PostMapping("/rooms/{number}/booking")
    String book(@PathVariable int number) {
        return rooms.book(number);
    }

    @GetMapping("/open/clean")
    CompletableFuture<String> clean(@RequestParam int number) {
        return rooms.clean(number);
    }

    @PostMapping("/open/echo")
    Room echo(@RequestBody Room room) {
        meters.counter("office.echoes", "kind", "room").increment();
        return room;
    }

    /** Asks this program itself. */
    @GetMapping("/open/relay")
    Map<String, Object> relay(@RequestParam int port) {
        String base = "http://127.0.0.1:" + port;
        Room found = client.get().uri(base + "/open/rooms/{number}", 2).retrieve().body(Room.class);
        Room echo = client.post().uri(base + "/open/echo").body(new Room(9, "ninth", List.of())).retrieve().body(Room.class);
        String refused;
        try {
            refused = client.get().uri(base + "/me").retrieve().body(String.class);
        } catch (HttpClientErrorException e) {
            refused = e.getStatusCode() + " " + e.getMessage();
        }
        return new java.util.TreeMap<>(Map.of("found", found, "echo", echo, "refused", refused));
    }

    @GetMapping("/open/events")
    SseEmitter events() {
        SseEmitter emitter = new SseEmitter();
        Thread.ofVirtual().start(() -> {
            try {
                for (int i = 0; i < 3; i++) emitter.send(SseEmitter.event().id("" + i).name("step").data(new Room(i, "r" + i, List.of("a"))));
                emitter.complete();
            } catch (Exception e) {
                emitter.completeWithError(e);
            }
        });
        return emitter;
    }

    @ExceptionHandler(IllegalArgumentException.class)
    @ResponseStatus(HttpStatus.NOT_FOUND)
    Map<String, String> missing(IllegalArgumentException e) {
        return Map.of("problem", e.getMessage());
    }
}
