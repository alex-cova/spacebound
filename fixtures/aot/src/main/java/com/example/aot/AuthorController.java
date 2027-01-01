package com.example.aot;

import java.util.List;
import org.springframework.transaction.annotation.Transactional;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PathVariable;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.RestController;

@RestController
public class AuthorController {
    private final Authors authors;

    public AuthorController(Authors authors) {
        this.authors = authors;
    }

    @PostMapping("/authors/{name}/{title}")
    @Transactional
    public List<String> add(@PathVariable String name, @PathVariable String title) {
        Author author = authors.findByName(name).orElseGet(() -> authors.save(new Author(name)));
        author.getBooks().add(new Book(title, author));
        return titles(author);
    }

    @GetMapping("/authors")
    public List<String> names() {
        return authors.names();
    }

    @GetMapping("/authors/{name}")
    public List<String> books(@PathVariable String name) {
        return authors.findByName(name).map(AuthorController::titles).orElse(List.of());
    }

    /** A collection that is read only when it is used needs no proxy class. */
    @GetMapping("/authors/{name}/lazy")
    @Transactional(readOnly = true)
    public int count(@PathVariable String name) {
        return authors.findAll().stream().filter(a -> a.getName().equals(name))
                .mapToInt(a -> a.getBooks().size()).sum();
    }

    /** A reference and a lazy association, which Hibernate stands in for with proxies on the JVM. */
    @GetMapping("/references/{title}")
    @Transactional(readOnly = true)
    public String reference(@PathVariable String title) {
        Author first = authors.findByName(title).orElseThrow();
        Author again = authors.getReferenceById(first.getId());
        Book book = again.getBooks().get(0);
        return again.getName() + " " + book.getAuthor().getName() + " " + (again == first);
    }

    private static List<String> titles(Author author) {
        return author.getBooks().stream().map(Book::getTitle).sorted().toList();
    }
}
