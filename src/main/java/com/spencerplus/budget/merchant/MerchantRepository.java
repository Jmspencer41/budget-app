package com.spencerplus.budget.merchant;

import java.util.List;
import java.util.Optional;
import java.util.UUID;
import org.springframework.data.jpa.repository.JpaRepository;

public interface MerchantRepository extends JpaRepository<Merchant, UUID> {
	Optional<Merchant> findByBudgetIdAndNameKey(UUID budgetId, String nameKey);
	List<Merchant> findByBudgetIdOrderByNameAsc(UUID budgetId);
}
