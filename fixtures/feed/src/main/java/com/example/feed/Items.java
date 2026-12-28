package com.example.feed;

import org.springframework.data.domain.Pageable;
import org.springframework.data.r2dbc.repository.Modifying;
import org.springframework.data.r2dbc.repository.Query;
import org.springframework.data.repository.reactive.ReactiveCrudRepository;
import reactor.core.publisher.Flux;
import reactor.core.publisher.Mono;

public interface Items extends ReactiveCrudRepository<Item, Long> {
    Flux<Item> findByAuthorOrderByVotesDesc(String author);

    Flux<Item> findAllBy(Pageable page);

    @Query("select sum(votes) from item where author = :author")
    Mono<Long> votesOf(String author);

    @Modifying
    @Query("update item set votes = votes + 1 where id = :id")
    Mono<Integer> vote(Long id);
}
