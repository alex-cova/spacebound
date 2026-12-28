package com.example.feed;

import jakarta.validation.Valid;
import java.time.Duration;
import java.util.Map;
import org.springframework.data.domain.PageRequest;
import org.springframework.data.domain.Sort;
import org.springframework.http.HttpStatus;
import org.springframework.http.MediaType;
import org.springframework.http.ProblemDetail;
import org.springframework.http.codec.ServerSentEvent;
import org.springframework.http.codec.multipart.FilePart;
import org.springframework.transaction.annotation.Transactional;
import org.springframework.web.bind.annotation.ExceptionHandler;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PathVariable;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.RequestBody;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RequestParam;
import org.springframework.web.bind.annotation.RequestPart;
import org.springframework.web.bind.annotation.ResponseStatus;
import org.springframework.web.bind.annotation.RestController;
import org.springframework.web.server.ResponseStatusException;
import reactor.core.publisher.Flux;
import reactor.core.publisher.Mono;

@RestController
@RequestMapping("/items")
public class ItemController {
    private final Items items;
    private final Counter counter;

    ItemController(Items items, Counter counter) {
        this.items = items;
        this.counter = counter;
    }

    @GetMapping
    Flux<Item> all(@RequestParam(defaultValue = "0") int page, @RequestParam(defaultValue = "2") int size) {
        return items.findAllBy(PageRequest.of(page, size, Sort.by("title")));
    }

    @GetMapping("/{id}")
    Mono<Item> one(@PathVariable Long id) {
        return items.findById(id).switchIfEmpty(Mono.error(new ResponseStatusException(HttpStatus.NOT_FOUND, "no item " + id)));
    }

    @GetMapping("/by/{author}")
    Mono<Map<String, Object>> by(@PathVariable String author) {
        return Mono.zip(items.findByAuthorOrderByVotesDesc(author).map(Item::title).collectList(), items.votesOf(author),
            (titles, votes) -> Map.<String, Object>of("titles", titles, "votes", votes)).map(java.util.TreeMap::new);
    }

    @PostMapping
    @ResponseStatus(HttpStatus.CREATED)
    Mono<Item> add(@Valid @RequestBody Mono<Item> item) {
        return item.flatMap(items::save);
    }

    /** Both or none: the second save fails for a title that is too long. */
    @PostMapping("/two")
    @Transactional
    public Mono<Long> addTwo(@RequestBody Flux<Item> two) {
        return two.concatMap(items::save).then(items.count());
    }

    @PostMapping("/{id}/vote")
    Mono<Integer> vote(@PathVariable Long id) {
        return items.vote(id);
    }

    @GetMapping(path = "/events", produces = MediaType.TEXT_EVENT_STREAM_VALUE)
    Flux<ServerSentEvent<Item>> events() {
        return items.findAll().take(2).delayElements(Duration.ofMillis(20))
            .index((n, item) -> ServerSentEvent.<Item>builder(item).id("" + n).event("item").build());
    }

    @GetMapping(path = "/lines", produces = MediaType.APPLICATION_NDJSON_VALUE)
    Flux<Item> lines() {
        return items.findAll().take(2);
    }

    @GetMapping("/counted/{text}")
    Mono<Integer> counted(@PathVariable String text) {
        return counter.count(text);
    }

    @PostMapping(path = "/upload", consumes = MediaType.MULTIPART_FORM_DATA_VALUE)
    Mono<String> upload(@RequestPart("file") FilePart file, @RequestPart("note") String note) {
        return file.content().map(part -> {
            int size = part.readableByteCount();
            org.springframework.core.io.buffer.DataBufferUtils.release(part);
            return size;
        }).reduce(0, Integer::sum).map(size -> file.filename() + " " + size + " " + note);
    }

    @ExceptionHandler
    ProblemDetail refused(org.springframework.dao.DataIntegrityViolationException e) {
        return ProblemDetail.forStatusAndDetail(HttpStatus.CONFLICT, "the database refused it");
    }
}
