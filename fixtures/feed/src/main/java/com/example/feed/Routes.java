package com.example.feed;

import static org.springframework.web.reactive.function.server.RequestPredicates.accept;

import java.net.URI;
import java.time.Duration;
import java.util.List;
import java.util.Map;
import java.util.concurrent.CopyOnWriteArrayList;
import org.springframework.context.annotation.Bean;
import org.springframework.context.annotation.Configuration;
import org.springframework.http.HttpStatusCode;
import org.springframework.http.MediaType;
import org.springframework.security.config.Customizer;
import org.springframework.security.config.annotation.method.configuration.EnableReactiveMethodSecurity;
import org.springframework.security.config.annotation.web.reactive.EnableWebFluxSecurity;
import org.springframework.security.config.web.server.ServerHttpSecurity;
import org.springframework.security.core.userdetails.MapReactiveUserDetailsService;
import org.springframework.security.core.userdetails.User;
import org.springframework.security.web.server.SecurityWebFilterChain;
import org.springframework.web.reactive.HandlerMapping;
import org.springframework.web.reactive.function.client.WebClient;
import org.springframework.web.reactive.function.server.RouterFunction;
import org.springframework.web.reactive.function.server.RouterFunctions;
import org.springframework.web.reactive.function.server.ServerResponse;
import org.springframework.web.reactive.handler.SimpleUrlHandlerMapping;
import org.springframework.web.reactive.socket.WebSocketHandler;
import org.springframework.web.reactive.socket.WebSocketMessage;
import org.springframework.web.reactive.socket.client.ReactorNettyWebSocketClient;
import reactor.core.publisher.Flux;
import reactor.core.publisher.Mono;

@Configuration
@EnableWebFluxSecurity
@EnableReactiveMethodSecurity
public class Routes {
    @Bean
    RouterFunction<ServerResponse> functional(Items items) {
        return RouterFunctions.route()
            .GET("/f/hello/{name}", request -> ServerResponse.ok().bodyValue("hello " + request.pathVariable("name")))
            .GET("/f/page", accept(MediaType.TEXT_HTML), request -> ServerResponse.ok()
                .render("items", Map.of("title", "The feed", "items", items.findAll().filter(item -> item.id() < 4))))
            .GET("/f/me", request -> request.principal().flatMap(who -> ServerResponse.ok().bodyValue("you are " + who.getName())))
            .onError(IllegalStateException.class, (e, request) -> ServerResponse.badRequest().bodyValue("wrong: " + e.getMessage()))
            .GET("/f/fails", request -> Mono.error(new IllegalStateException("as asked")))
            .build();
    }

    /** Asks this very program with the reactive client: first a list, then one that is missing. */
    @Bean
    RouterFunction<ServerResponse> relay(WebClient.Builder builder) {
        return RouterFunctions.route().GET("/f/relay", request -> {
            WebClient client = builder.baseUrl("http://127.0.0.1:" + request.queryParam("port").orElseThrow()).build();
            Mono<List<String>> titles = client.get().uri("/items?size=3").retrieve().bodyToFlux(Item.class).map(Item::title).collectList();
            Mono<Integer> missing = client.get().uri("/items/99").exchangeToMono(answer -> Mono.just(answer.statusCode()).map(HttpStatusCode::value));
            Mono<Long> events = client.get().uri("/items/events").retrieve().bodyToFlux(String.class).count();
            return ServerResponse.ok().body(Mono.zip(titles, missing, events).map(Object::toString).timeout(Duration.ofSeconds(5)), String.class);
        }).build();
    }

    /** Talks with this program's own web socket. */
    @Bean
    RouterFunction<ServerResponse> talk() {
        return RouterFunctions.route().GET("/f/talk", request -> {
            List<String> heard = new CopyOnWriteArrayList<>();
            URI address = URI.create("ws://127.0.0.1:" + request.queryParam("port").orElseThrow() + "/socket");
            Mono<Void> talk = new ReactorNettyWebSocketClient().execute(address, session ->
                session.send(Flux.just("one", "two").map(session::textMessage))
                    .and(session.receive().map(WebSocketMessage::getPayloadAsText).doOnNext(heard::add)));
            return talk.timeout(Duration.ofSeconds(5)).then(Mono.defer(() -> ServerResponse.ok().bodyValue(heard)));
        }).build();
    }

    @Bean
    HandlerMapping sockets() {
        WebSocketHandler echo = session -> session.send(session.receive().take(2)
            .map(message -> session.textMessage("echo " + message.getPayloadAsText()))
            .concatWith(Flux.just(session.textMessage("bye"))));
        return new SimpleUrlHandlerMapping(Map.of("/socket", echo), -1);
    }

    @Bean
    SecurityWebFilterChain security(ServerHttpSecurity http) {
        return http.csrf(ServerHttpSecurity.CsrfSpec::disable).httpBasic(Customizer.withDefaults())
            .authorizeExchange(rules -> rules.pathMatchers("/f/me", "/actuator/metrics/**").authenticated().anyExchange().permitAll())
            .build();
    }

    @Bean
    MapReactiveUserDetailsService users() {
        return new MapReactiveUserDetailsService(User.withUsername("ann").password("{noop}one").roles("USER").build());
    }
}
