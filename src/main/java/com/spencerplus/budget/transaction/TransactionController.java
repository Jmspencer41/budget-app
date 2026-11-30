package com.spencerplus.budget.transaction;

import java.time.LocalDate;
import java.util.List;
import java.util.UUID;
import org.springframework.format.annotation.DateTimeFormat;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PathVariable;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.RequestBody;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RequestParam;
import org.springframework.web.bind.annotation.RestController;
import org.springframework.web.bind.annotation.DeleteMapping;

import jakarta.validation.Valid;

@RestController
@RequestMapping("/api/transactions")
public class TransactionController {

	private final TransactionService transactionService;

	public TransactionController(TransactionService transactionService) {
		this.transactionService = transactionService;
	}

	@PostMapping
	public TransactionResponse createTransaction(@Valid @RequestBody CreateTransactionRequest request) {
		return transactionService.createTransaction(
				request.categoryId(),
				request.merchantName(),
				request.description(),
				request.amountCents(),
				request.transactionDate()
				);
	}

	@DeleteMapping("/{id}")
	public void deleteTransaction(@PathVariable UUID id) {
	    transactionService.deleteTransaction(id);
	}

	@GetMapping("/category/{categoryId}")
	public List<TransactionResponse> getTransactionsForCategory(
			@PathVariable UUID categoryId,
			@RequestParam(required = false) @DateTimeFormat(iso = DateTimeFormat.ISO.DATE) LocalDate from, // optional start date, format yyyy-MM-dd, null if not sent
			@RequestParam(required = false) @DateTimeFormat(iso = DateTimeFormat.ISO.DATE) LocalDate to) { // optional end date, format yyyy-MM-dd, null if not sent
		return transactionService.getTransactionForCategory(categoryId, from, to); // the service fills in store names
	}

}
