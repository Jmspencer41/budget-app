package com.spencerplus.budget.merchant;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertNull;
import static org.junit.jupiter.api.Assertions.assertSame;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.Mockito.never;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.verifyNoInteractions;
import static org.mockito.Mockito.when;
import java.util.Optional;
import java.util.UUID;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.extension.ExtendWith;
import org.mockito.Mock;
import org.mockito.junit.jupiter.MockitoExtension;
import org.springframework.dao.DataIntegrityViolationException;
import com.spencerplus.budget.config.AccessService;

@ExtendWith(MockitoExtension.class)
class MerchantServiceTest {

	@Mock private MerchantRepository merchantRepository;
	@Mock private AccessService accessService;

	private MerchantService service;
	private final UUID budgetId = UUID.randomUUID();

	@BeforeEach
	void setUp() {
		service = new MerchantService(merchantRepository, accessService);
	}

	@Test
	void keyIgnoresCaseSpacesAndPunctuation() {
		assertEquals("walmart", MerchantService.toKey("Wal-Mart"));
		assertEquals("walmart", MerchantService.toKey("  walmart "));
		assertEquals("walmart", MerchantService.toKey("WAL MART"));
		assertEquals("7eleven", MerchantService.toKey("7-Eleven"));
		assertEquals("att", MerchantService.toKey("AT&T"));
		assertEquals("kroger452", MerchantService.toKey("Kroger #452"));
	}

	@Test
	void keyIsNullWhenNothingIsLeft() {
		assertNull(MerchantService.toKey(null));
		assertNull(MerchantService.toKey(""));
		assertNull(MerchantService.toKey("  - & "));
	}

	@Test
	void cleanNameTrimsAndCollapsesSpaces() {
		assertEquals("Wal Mart", MerchantService.cleanName("  Wal    Mart "));
		assertEquals("Wal-Mart", MerchantService.cleanName("Wal-Mart"));
	}

	@Test
	void blankNameMeansNoStore() {
		assertNull(service.findOrCreate(budgetId, "   "));
		assertNull(service.findOrCreate(budgetId, null));
		verifyNoInteractions(merchantRepository);
	}

	@Test
	void existingStoreIsReused() {
		Merchant existing = new Merchant();
		when(merchantRepository.findByBudgetIdAndNameKey(budgetId, "walmart")).thenReturn(Optional.of(existing));

		assertSame(existing, service.findOrCreate(budgetId, "WAL-MART"));
		verify(merchantRepository, never()).saveAndFlush(any());
	}

	@Test
	void newStoreIsSavedWithCleanNameAndKey() {
		when(merchantRepository.findByBudgetIdAndNameKey(budgetId, "walmart")).thenReturn(Optional.empty());
		when(merchantRepository.saveAndFlush(any(Merchant.class))).thenAnswer(invocation -> invocation.getArgument(0));

		Merchant saved = service.findOrCreate(budgetId, "  Wal-Mart ");
		assertEquals(budgetId, saved.getBudgetId());
		assertEquals("Wal-Mart", saved.getName());
		assertEquals("walmart", saved.getNameKey());
	}

	@Test
	void duplicateInsertUsesTheOtherRequestsStore() { // the race: both looked, both missed, the other insert won
		Merchant other = new Merchant();
		when(merchantRepository.findByBudgetIdAndNameKey(budgetId, "walmart"))
				.thenReturn(Optional.empty())
				.thenReturn(Optional.of(other));
		when(merchantRepository.saveAndFlush(any(Merchant.class))).thenThrow(new DataIntegrityViolationException("duplicate"));

		assertSame(other, service.findOrCreate(budgetId, "Walmart"));
	}

}
