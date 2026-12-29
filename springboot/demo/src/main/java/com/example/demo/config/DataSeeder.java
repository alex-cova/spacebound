package com.example.demo.config;

import com.example.demo.model.Category;
import com.example.demo.model.Product;
import com.example.demo.repository.ProductRepository;
import java.math.BigDecimal;
import java.util.List;
import org.springframework.boot.CommandLineRunner;
import org.springframework.stereotype.Component;

@Component
public class DataSeeder implements CommandLineRunner {

	private final ProductRepository products;

	public DataSeeder(ProductRepository products) {
		this.products = products;
	}

	@Override
	public void run(String... args) {
		if (products.count() > 0) {
			return;
		}
		products.saveAll(List.of(
				new Product("Wireless Headphones", "Noise-cancelling over-ear headphones",
						new BigDecimal("129.99"), 40, Category.ELECTRONICS),
				new Product("Mechanical Keyboard", "Hot-swappable 75% keyboard",
						new BigDecimal("89.50"), 65, Category.ELECTRONICS),
				new Product("Clean Code", "A handbook of agile software craftsmanship",
						new BigDecimal("34.95"), 120, Category.BOOKS),
				new Product("Ceramic Pour-Over Set", "Coffee dripper with carafe",
						new BigDecimal("42.00"), 25, Category.HOME),
				new Product("Trail Running Shoes", "Lightweight shoes with extra grip",
						new BigDecimal("110.00"), 30, Category.SPORTS)));
	}
}
