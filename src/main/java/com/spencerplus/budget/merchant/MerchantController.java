package com.spencerplus.budget.merchant;

import java.util.ArrayList;
import java.util.List;
import java.util.UUID;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PathVariable;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RestController;

// Stores are created through POST /api/transactions (merchantName), so for now this only lists them.
@RestController
@RequestMapping("/api/merchants")
public class MerchantController {

	private final MerchantService merchantService;

	public MerchantController(MerchantService merchantService) {
		this.merchantService = merchantService;
	}

	@GetMapping("/budget/{budgetId}")
	public List<MerchantResponse> listForBudget(@PathVariable UUID budgetId) {
		List<Merchant> merchants = merchantService.listForBudget(budgetId);
		List<MerchantResponse> response = new ArrayList<>();
		for (Merchant merchant : merchants) {
			response.add(MerchantResponse.fromEntity(merchant));
		}
		return response;
	}

}
