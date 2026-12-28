package com.example.post;

import java.io.IOException;
import java.math.BigDecimal;
import java.net.URI;
import java.net.http.HttpClient;
import java.net.http.WebSocket;
import java.nio.charset.StandardCharsets;
import java.security.KeyPair;
import java.security.KeyPairGenerator;
import java.security.interfaces.RSAPrivateKey;
import java.security.interfaces.RSAPublicKey;
import java.time.Instant;
import java.time.LocalDateTime;
import java.time.temporal.ChronoUnit;
import java.util.ArrayList;
import java.util.List;
import java.util.Map;
import java.util.TreeMap;
import java.util.concurrent.CompletionStage;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.TimeUnit;

import com.nimbusds.jose.jwk.JWKSet;
import com.nimbusds.jose.jwk.RSAKey;
import com.nimbusds.jose.jwk.source.ImmutableJWKSet;
import jakarta.validation.Valid;
import jakarta.validation.constraints.NotBlank;
import jakarta.validation.constraints.Positive;
import org.springframework.boot.CommandLineRunner;
import org.springframework.boot.SpringApplication;
import org.springframework.boot.autoconfigure.SpringBootApplication;
import org.springframework.context.annotation.Bean;
import org.springframework.dao.DuplicateKeyException;
import org.springframework.http.HttpStatus;
import org.springframework.http.ProblemDetail;
import org.springframework.http.ResponseEntity;
import org.springframework.jdbc.core.simple.JdbcClient;
import org.springframework.security.config.annotation.web.builders.HttpSecurity;
import org.springframework.security.config.Customizer;
import org.springframework.security.oauth2.jose.jws.SignatureAlgorithm;
import org.springframework.security.oauth2.jwt.JwtClaimsSet;
import org.springframework.security.oauth2.jwt.Jwt;
import org.springframework.security.oauth2.jwt.JwtDecoder;
import org.springframework.security.oauth2.jwt.JwtEncoder;
import org.springframework.security.oauth2.jwt.JwtEncoderParameters;
import org.springframework.security.oauth2.jwt.NimbusJwtDecoder;
import org.springframework.security.oauth2.jwt.NimbusJwtEncoder;
import org.springframework.security.core.annotation.AuthenticationPrincipal;
import org.springframework.security.web.SecurityFilterChain;
import org.springframework.stereotype.Component;
import org.springframework.stereotype.Controller;
import org.springframework.stereotype.Repository;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;
import org.springframework.ui.Model;
import org.springframework.web.bind.annotation.ControllerAdvice;
import org.springframework.web.bind.annotation.ExceptionHandler;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PathVariable;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.PutMapping;
import org.springframework.web.bind.annotation.RequestBody;
import org.springframework.web.bind.annotation.RequestParam;
import org.springframework.web.bind.annotation.ResponseBody;
import org.springframework.web.bind.annotation.RestController;
import org.springframework.web.multipart.MultipartFile;
import org.springframework.web.servlet.mvc.method.annotation.StreamingResponseBody;
import org.springframework.web.servlet.support.ServletUriComponentsBuilder;
import org.springframework.web.socket.CloseStatus;
import org.springframework.web.socket.TextMessage;
import org.springframework.web.socket.WebSocketSession;
import org.springframework.web.socket.config.annotation.EnableWebSocket;
import org.springframework.web.socket.config.annotation.WebSocketConfigurer;
import org.springframework.web.socket.config.annotation.WebSocketHandlerRegistry;
import org.springframework.web.socket.handler.TextWebSocketHandler;

/** SQL with migrations and transactions, signed tokens, uploads, streams, templates and web sockets. */
@SpringBootApplication
@EnableWebSocket
public class PostApplication implements WebSocketConfigurer {
    private final Echo echo;

    PostApplication(Echo echo) {
        this.echo = echo;
    }

    public static void main(String[] args) {
        SpringApplication.run(PostApplication.class, args);
    }

    @Override
    public void registerWebSocketHandlers(WebSocketHandlerRegistry registry) {
        registry.addHandler(echo, "/echo");
    }

    @Bean
    static KeyPair keys() throws Exception {
        KeyPairGenerator generator = KeyPairGenerator.getInstance("RSA");
        generator.initialize(2048);
        return generator.generateKeyPair();
    }

    @Bean
    static JwtDecoder decoder(KeyPair keys) {
        return NimbusJwtDecoder.withPublicKey((RSAPublicKey) keys.getPublic()).build();
    }

    @Bean
    static JwtEncoder encoder(KeyPair keys) {
        RSAKey key = new RSAKey.Builder((RSAPublicKey) keys.getPublic()).privateKey((RSAPrivateKey) keys.getPrivate()).build();
        return new NimbusJwtEncoder(new ImmutableJWKSet<>(new JWKSet(key)));
    }

    @Bean
    static SecurityFilterChain security(HttpSecurity http) throws Exception {
        return http.authorizeHttpRequests(requests -> requests
                        .requestMatchers("/private/**").hasAuthority("SCOPE_mail")
                        .anyRequest().permitAll())
                .csrf(csrf -> csrf.disable())
                .oauth2ResourceServer(server -> server.jwt(Customizer.withDefaults()))
                .build();
    }

    @Bean
    static CommandLineRunner count(Letters letters) {
        return arguments -> System.out.println("letters at the start: " + letters.all().size());
    }
}

record Letter(Integer id, @NotBlank String sender, @NotBlank String subject, LocalDateTime sent, @Positive BigDecimal weight) {}

@Repository
class Letters {
    private final JdbcClient jdbc;

    Letters(JdbcClient jdbc) {
        this.jdbc = jdbc;
    }

    List<Letter> all() {
        return jdbc.sql("select * from letters order by id").query(Letter.class).list();
    }

    java.util.Optional<Letter> find(int id) {
        return jdbc.sql("select * from letters where id = :id").param("id", id).query(Letter.class).optional();
    }

    int add(Letter letter) {
        var key = new org.springframework.jdbc.support.GeneratedKeyHolder();
        jdbc.sql("insert into letters (sender, subject, sent, weight) values (?, ?, ?, ?)")
                .params(letter.sender(), letter.subject(), LocalDateTime.of(2024, 5, 6, 7, 8), letter.weight()).update(key, "id");
        return key.getKey().intValue();
    }
}

@Service
class Office {
    private final Letters letters;

    Office(Letters letters) {
        this.letters = letters;
    }

    /** All or none of them. */
    @Transactional
    public List<Integer> send(List<Letter> many) {
        List<Integer> ids = new ArrayList<>();
        for (Letter letter : many) ids.add(letters.add(letter));
        return ids;
    }
}

@Component
class Echo extends TextWebSocketHandler {
    @Override
    protected void handleTextMessage(WebSocketSession session, TextMessage message) throws Exception {
        session.sendMessage(new TextMessage("echo " + message.getPayload()));
        if (message.getPayload().equals("bye")) session.close(new CloseStatus(4000, "as asked"));
    }
}

@RestController
class LetterController {
    private final Letters letters;
    private final Office office;
    private final JwtEncoder encoder;

    LetterController(Letters letters, Office office, JwtEncoder encoder) {
        this.letters = letters;
        this.office = office;
        this.encoder = encoder;
    }

    @GetMapping("/letters")
    List<Letter> all() {
        return letters.all();
    }

    @GetMapping("/letters/{id}")
    ResponseEntity<Letter> one(@PathVariable int id) {
        return ResponseEntity.of(letters.find(id));
    }

    @PostMapping("/letters")
    ResponseEntity<Letter> add(@Valid @RequestBody Letter letter) {
        int id = letters.add(letter);
        URI place = ServletUriComponentsBuilder.fromCurrentRequestUri().path("/{id}").buildAndExpand(id).toUri();
        return ResponseEntity.created(place).body(letters.find(id).orElseThrow());
    }

    @PutMapping("/letters")
    List<Integer> many(@RequestBody List<Letter> many) {
        return office.send(many);
    }

    @PostMapping("/token")
    String token(@RequestParam String name, @RequestParam(defaultValue = "mail") String scope, @RequestParam(defaultValue = "60") int seconds) {
        Instant now = Instant.now().truncatedTo(ChronoUnit.SECONDS);
        JwtClaimsSet claims = JwtClaimsSet.builder().subject(name).issuedAt(now.minusSeconds(1000)).expiresAt(now.plusSeconds(seconds)).claim("scope", scope).build();
        return encoder.encode(JwtEncoderParameters.from(claims)).getTokenValue();
    }

    @GetMapping("/private/name")
    Map<String, Object> name(@AuthenticationPrincipal Jwt token) {
        return new TreeMap<>(Map.of("name", token.getSubject(), "algorithm", token.getHeaders().get("alg"), "scope", token.getClaimAsString("scope")));
    }

    @PostMapping("/upload")
    Map<String, Object> upload(@RequestParam MultipartFile file, @RequestParam(required = false) String note) throws IOException {
        Map<String, Object> answer = new TreeMap<>();
        answer.put("name", file.getOriginalFilename());
        answer.put("type", file.getContentType());
        answer.put("size", file.getSize());
        answer.put("text", new String(file.getBytes(), StandardCharsets.UTF_8).strip());
        answer.put("note", note);
        return answer;
    }

    @GetMapping("/stream")
    ResponseEntity<StreamingResponseBody> stream() {
        return ResponseEntity.ok().header("X-Kind", "stream").body(out -> {
            for (int i = 0; i < 2000; i++) out.write(("line " + i + "\n").getBytes());
        });
    }

    /** A client of the echo of this program. */
    @GetMapping("/talk")
    List<String> talk(@RequestParam int port) throws Exception {
        List<String> heard = new ArrayList<>();
        CountDownLatch closed = new CountDownLatch(1);
        WebSocket socket = HttpClient.newHttpClient().newWebSocketBuilder()
                .buildAsync(URI.create("ws://127.0.0.1:" + port + "/echo"), new WebSocket.Listener() {
                    @Override
                    public CompletionStage<?> onText(WebSocket socket, CharSequence text, boolean last) {
                        heard.add(text + " " + last);
                        socket.request(1);
                        return null;
                    }

                    @Override
                    public CompletionStage<?> onClose(WebSocket socket, int code, String reason) {
                        heard.add(code + " " + reason);
                        closed.countDown();
                        return null;
                    }
                }).get(5, TimeUnit.SECONDS);
        socket.sendText("one", true).get();
        socket.sendText("bye", true).get();
        heard.add("" + closed.await(5, TimeUnit.SECONDS));
        return heard;
    }
}

@Controller
class PageController {
    private final Letters letters;

    PageController(Letters letters) {
        this.letters = letters;
    }

    @GetMapping("/page")
    String page(Model model) {
        model.addAttribute("letters", letters.all());
        return "letters";
    }
}

@ControllerAdvice
class Problems {
    @ExceptionHandler(DuplicateKeyException.class)
    @ResponseBody
    ProblemDetail twice(DuplicateKeyException e) {
        ProblemDetail problem = ProblemDetail.forStatusAndDetail(HttpStatus.CONFLICT, "there is such a letter");
        problem.setProperty("kind", e.getClass().getSimpleName());
        return problem;
    }
}
