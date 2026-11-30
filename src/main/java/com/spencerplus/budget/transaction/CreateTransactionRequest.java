package com.spencerplus.budget.transaction;

import java.time.LocalDate;
import java.util.UUID;
import jakarta.validation.constraints.NotNull;
import jakarta.validation.constraints.Positive;
import jakarta.validation.constraints.Size;

public record CreateTransactionRequest(
		@NotNull UUID categoryId,
		@Size(max = 100, message = "Store names can be up to 100 characters") String merchantName, // optional; the server finds or creates the store
		@Size(max = 255) String description,
		@Positive long amountCents,
		@NotNull LocalDate transactionDate
	) {}
