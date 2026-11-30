package com.spencerplus.budget.merchant;

import java.util.UUID;

public record MerchantResponse(UUID id, String name) {

	public static MerchantResponse fromEntity(Merchant merchant) {
		return new MerchantResponse(merchant.getId(), merchant.getName());
	}

}
