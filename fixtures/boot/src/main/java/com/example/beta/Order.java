package com.example.beta;

import java.math.BigDecimal;
import java.util.List;

public record Order(long id, String customer, BigDecimal total, List<String> items) {}
