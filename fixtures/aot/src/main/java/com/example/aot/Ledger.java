package com.example.aot;

import java.io.IOException;
import java.util.List;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;
import org.springframework.transaction.support.TransactionSynchronizationManager;

/** A class proxy: a transaction around each call that says so. */
@Service
public class Ledger {
    private final JdbcTemplate jdbc;

    public Ledger(JdbcTemplate jdbc) {
        this.jdbc = jdbc;
    }

    @Transactional
    public String add(String name, int amount) throws IOException {
        jdbc.update("insert into entry values (?, ?)", name, amount);
        if (amount < 0) {
            throw new IllegalArgumentException("negative amount for " + name);
        }
        // A checked exception commits.
        if (amount == 0) {
            throw new IOException("nothing to add for " + name);
        }
        return "added in a transaction: " + TransactionSynchronizationManager.isActualTransactionActive();
    }

    public List<String> entries() {
        return jdbc.query("select name, amount from entry order by name",
                (row, number) -> row.getString(1) + "=" + row.getInt(2));
    }
}
