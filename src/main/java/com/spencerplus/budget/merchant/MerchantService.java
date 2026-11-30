package com.spencerplus.budget.merchant;

import java.util.HashMap;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.Optional;
import java.util.UUID;
import org.springframework.dao.DataIntegrityViolationException;
import org.springframework.stereotype.Service;
import com.spencerplus.budget.config.AccessService;

@Service
public class MerchantService {

	private final MerchantRepository merchantRepository;
	private final AccessService accessService;

	public MerchantService(MerchantRepository merchantRepository, AccessService accessService) {
		this.merchantRepository = merchantRepository;
		this.accessService = accessService;
	}

	/**
	 * The matching key for a store name: lowercase, letters and digits only.
	 * "Wal-Mart", " walmart ", and "WAL MART" all give "walmart". Returns null when
	 * nothing is left (null, blank, or only symbols), which means "no store".
	 */
	public static String toKey(String rawName) {
		if (rawName == null) {
			return null;
		}
		String lower = rawName.toLowerCase(Locale.ROOT);
		StringBuilder key = new StringBuilder();
		int i = 0;
		while (i < lower.length()) {
			int codePoint = lower.codePointAt(i); // code points, so letters outside basic English count too
			if (Character.isLetterOrDigit(codePoint)) {
				key.appendCodePoint(codePoint);
			}
			i += Character.charCount(codePoint);
		}
		if (key.length() == 0) {
			return null;
		}
		return key.toString();
	}

	/** The name people see: trimmed, with single spaces between words. "  Wal   Mart " gives "Wal Mart". */
	public static String cleanName(String rawName) {
		if (rawName == null) {
			return null;
		}
		String[] words = rawName.trim().split("\\s+");
		StringBuilder name = new StringBuilder();
		for (String word : words) {
			if (word.isEmpty()) {
				continue;
			}
			if (name.length() > 0) {
				name.append(' ');
			}
			name.append(word);
		}
		return name.toString();
	}

	/**
	 * Returns the budget's store that matches rawName, creating it the first time.
	 * Returns null when rawName has no letters or digits.
	 * No access check: only called by TransactionService after its own check on the category.
	 * Must not run inside a surrounding transaction (see TransactionService.createTransaction).
	 */
	public Merchant findOrCreate(UUID budgetId, String rawName) {
		String key = toKey(rawName);
		if (key == null) {
			return null;
		}

		Optional<Merchant> existing = merchantRepository.findByBudgetIdAndNameKey(budgetId, key);
		if (existing.isPresent()) {
			return existing.get();
		}

		Merchant merchant = new Merchant();
		merchant.setBudgetId(budgetId);
		merchant.setName(cleanName(rawName));
		merchant.setNameKey(key);
		try {
			return merchantRepository.saveAndFlush(merchant);
		} catch (DataIntegrityViolationException duplicate) {
			// Two people added the same new store at the same moment. The other insert won, so use its row.
			return merchantRepository.findByBudgetIdAndNameKey(budgetId, key).orElseThrow(() -> duplicate);
		}
	}

	/** Store ID to display name for one budget. No access check: only called after the caller checked the budget. */
	public Map<UUID, String> getNamesForBudget(UUID budgetId) {
		Map<UUID, String> names = new HashMap<>();
		for (Merchant merchant : merchantRepository.findByBudgetIdOrderByNameAsc(budgetId)) {
			names.put(merchant.getId(), merchant.getName());
		}
		return names;
	}

	public List<Merchant> listForBudget(UUID budgetId) {
		accessService.requireMember(budgetId); // any member, viewers included, can see the store list
		return merchantRepository.findByBudgetIdOrderByNameAsc(budgetId);
	}

}
