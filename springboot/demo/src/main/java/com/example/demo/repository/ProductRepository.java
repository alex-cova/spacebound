package com.example.demo.repository;

import com.example.demo.model.Category;
import com.example.demo.model.Product;
import org.springframework.data.domain.Page;
import org.springframework.data.domain.Pageable;
import org.springframework.data.jpa.repository.JpaRepository;
import org.springframework.data.jpa.repository.Query;
import org.springframework.data.repository.query.Param;

public interface ProductRepository extends JpaRepository<Product, Long> {

	Page<Product> findByActive(boolean active, Pageable pageable);

	Page<Product> findByCategory(Category category, Pageable pageable);

	Page<Product> findByCategoryAndActive(Category category, boolean active, Pageable pageable);

	@Query("select p from Product p where lower(p.name) like lower(concat('%', :q, '%'))")
	Page<Product> searchByName(@Param("q") String q, Pageable pageable);

	@Query("select coalesce(sum(p.price * p.stockQuantity), 0) from Product p where p.active = true")
	java.math.BigDecimal totalActiveStockValue();
}
