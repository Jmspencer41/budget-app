package com.spencerplus.budget.transaction;

import java.time.LocalDate;
import java.util.ArrayList;
import java.util.List;
import java.util.Map;
import java.util.UUID;
import org.springframework.stereotype.Service;
import org.springframework.http.HttpStatus;
import org.springframework.web.server.ResponseStatusException;
import com.spencerplus.budget.category.Category;
import com.spencerplus.budget.config.AccessService;
import com.spencerplus.budget.merchant.Merchant;
import com.spencerplus.budget.merchant.MerchantService;

@Service
public class TransactionService {

	private final TransactionRepository transactionRepository;
	private final MerchantService merchantService;
	private final AccessService accessService;

	public TransactionService(TransactionRepository transactionRepository, MerchantService merchantService, AccessService accessService) {
		this.transactionRepository = transactionRepository;
		this.merchantService = merchantService;
		this.accessService = accessService;
	}

	// Not @Transactional on purpose: findOrCreate retries its lookup after a duplicate insert,
	// and a failed insert inside a surrounding transaction would make that retry fail too.
	public TransactionResponse createTransaction(UUID categoryId, String merchantName, String description, long amountCents, LocalDate transactionDate) {
		Category category = accessService.requireCategoryEditor(categoryId); // 404 or 403, and tells us which budget the store belongs to
		Merchant merchant = merchantService.findOrCreate(category.getBudgetId(), merchantName); // null when no store was entered

		Transaction transaction = new Transaction();
		transaction.setUserId(accessService.currentUserId());
		transaction.setCategoryId(categoryId);
		if (merchant != null) {
			transaction.setMerchantId(merchant.getId());
		}
		transaction.setDescription(description);
		transaction.setAmountCents(amountCents);
		transaction.setTransactionDate(transactionDate);
		Transaction saved = transactionRepository.save(transaction);

		String savedMerchantName = null;
		if (merchant != null) {
			savedMerchantName = merchant.getName();
		}
		return TransactionResponse.fromEntity(saved, savedMerchantName);
	}

	public void deleteTransaction(UUID transactionId) {
		Transaction transaction = transactionRepository.findById(transactionId)
			.orElseThrow(() -> new ResponseStatusException(HttpStatus.NOT_FOUND, "Transaction not found"));
		accessService.requireCategoryEditorOrNotFound(transaction.getCategoryId(), "Transaction not found");
		transactionRepository.deleteById(transactionId);
	}

	public List<TransactionResponse> getTransactionForCategory(UUID categoryId, LocalDate from, LocalDate to) {
		Category category = accessService.requireCategoryMember(categoryId);
		List<Transaction> transactions = findForCategory(categoryId, from, to);
		Map<UUID, String> merchantNames = merchantService.getNamesForBudget(category.getBudgetId()); // one query for every store name, not one per row

		List<TransactionResponse> responses = new ArrayList<>();
		for (Transaction transaction : transactions) {
			String merchantName = null;
			if (transaction.getMerchantId() != null) {
				merchantName = merchantNames.get(transaction.getMerchantId());
			}
			responses.add(TransactionResponse.fromEntity(transaction, merchantName));
		}
		return responses;
	}

	private List<Transaction> findForCategory(UUID categoryId, LocalDate from, LocalDate to) {
		if (from != null && to != null) {
			if (from.isAfter(to)) {
				throw new ResponseStatusException(HttpStatus.BAD_REQUEST, "'from' must be on or before 'to'");
			}
			return transactionRepository.findByCategoryIdAndTransactionDateBetween(categoryId, from, to);
		}
		if (from != null) {
			return transactionRepository.findByCategoryIdAndTransactionDateGreaterThanEqual(categoryId, from);
		}
		if (to != null) {
			return transactionRepository.findByCategoryIdAndTransactionDateLessThanEqual(categoryId, to);
		}
		return transactionRepository.findByCategoryId(categoryId);
	}

}
