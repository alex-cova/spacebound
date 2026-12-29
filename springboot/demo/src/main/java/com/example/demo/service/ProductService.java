package com.example.demo.service;

import com.example.demo.exception.ResourceNotFoundException;
import com.example.demo.model.Category;
import com.example.demo.model.Product;
import com.example.demo.repository.ProductRepository;
import java.math.BigDecimal;
import java.util.Map;
import org.springframework.data.domain.Page;
import org.springframework.data.domain.Pageable;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;

@Service
public class ProductService {

	private final ProductRepository products;

	public ProductService(ProductRepository products) {
		this.products = products;
	}

	public Page<Product> list(String q, Category category, Boolean active, Pageable pageable) {
		if (q != null && !q.isBlank()) {
			return products.searchByName(q.trim(), pageable);
		}
		if (category != null && active != null) {
			return products.findByCategoryAndActive(category, active, pageable);
		}
		if (category != null) {
			return products.findByCategory(category, pageable);
		}
		if (active != null) {
			return products.findByActive(active, pageable);
		}
		return products.findAll(pageable);
	}

	public Product get(long id) {
		return products.findById(id)
				.orElseThrow(() -> new ResourceNotFoundException("Product " + id + " not found"));
	}

	@Transactional
	public Product create(Product input) {
		input.setId(null);
		return products.save(input);
	}

	@Transactional
	public Product replace(long id, Product input) {
		Product existing = get(id);
		existing.setName(input.getName());
		existing.setDescription(input.getDescription());
		existing.setPrice(input.getPrice());
		existing.setStockQuantity(input.getStockQuantity());
		existing.setCategory(input.getCategory());
		existing.setActive(input.isActive());
		return products.save(existing);
	}

	@Transactional
	public Product adjustStock(long id, int delta) {
		Product existing = get(id);
		int next = existing.getStockQuantity() + delta;
		if (next < 0) {
			throw new IllegalArgumentException("Stock cannot go below zero");
		}
		existing.setStockQuantity(next);
		return products.save(existing);
	}

	@Transactional
	public void delete(long id) {
		if (!products.existsById(id)) {
			throw new ResourceNotFoundException("Product " + id + " not found");
		}
		products.deleteById(id);
	}

	public Map<String, Object> stats() {
		return Map.of(
				"totalProducts", products.count(),
				"totalActiveStockValue", products.totalActiveStockValue() == null
						? BigDecimal.ZERO : products.totalActiveStockValue());
	}
}
