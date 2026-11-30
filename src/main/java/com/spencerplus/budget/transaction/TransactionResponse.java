package com.spencerplus.budget.transaction;

import java.time.LocalDate;
import java.time.LocalDateTime;
import java.util.UUID;

public record TransactionResponse(

		UUID id,
		UUID categoryId,
		UUID userId,
		UUID merchantId,
		String merchantName,
		String description,
		long amountCents,
		LocalDate transactionDate,
		LocalDateTime createdAt

		) {

	// merchantName is looked up by the service, since the transaction row only stores merchant_id
	public static TransactionResponse fromEntity(Transaction transaction, String merchantName) {
		return new TransactionResponse(
				transaction.getId(),
				transaction.getCategoryId(),
				transaction.getUserId(),
				transaction.getMerchantId(),
				merchantName,
				transaction.getDescription(),
				transaction.getAmountCents(),
				transaction.getTransactionDate(),
				transaction.getCreatedAt()
		);

	}

}
