package com.example.demo.web;

import com.example.demo.model.Category;
import com.example.demo.model.Product;
import com.example.demo.service.ProductService;
import jakarta.validation.Valid;
import java.util.Map;
import org.springframework.data.domain.Page;
import org.springframework.data.domain.Pageable;
import org.springframework.data.web.PageableDefault;
import org.springframework.http.HttpStatus;
import org.springframework.web.bind.annotation.DeleteMapping;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PatchMapping;
import org.springframework.web.bind.annotation.PathVariable;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.PutMapping;
import org.springframework.web.bind.annotation.RequestBody;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RequestParam;
import org.springframework.web.bind.annotation.ResponseStatus;
import org.springframework.web.bind.annotation.RestController;

@RestController
@RequestMapping("/api/products")
public class ProductController {

	private final ProductService service;

	public ProductController(ProductService service) {
		this.service = service;
	}

	@GetMapping
	public Page<Product> list(
			@RequestParam(required = false) String q,
			@RequestParam(required = false) Category category,
			@RequestParam(required = false) Boolean active,
			@PageableDefault(size = 20) Pageable pageable) {
		return service.list(q, category, active, pageable);
	}

	@GetMapping("/{id}")
	public Product get(@PathVariable long id) {
		return service.get(id);
	}

	@PostMapping
	@ResponseStatus(HttpStatus.CREATED)
	public Product create(@Valid @RequestBody Product input) {
		return service.create(input);
	}

	@PutMapping("/{id}")
	public Product replace(@PathVariable long id, @Valid @RequestBody Product input) {
		return service.replace(id, input);
	}

	@PatchMapping("/{id}/stock")
	public Product adjustStock(@PathVariable long id, @RequestParam int delta) {
		return service.adjustStock(id, delta);
	}

	@DeleteMapping("/{id}")
	@ResponseStatus(HttpStatus.NO_CONTENT)
	public void delete(@PathVariable long id) {
		service.delete(id);
	}

	@GetMapping("/stats")
	public Map<String, Object> stats() {
		return service.stats();
	}
}
