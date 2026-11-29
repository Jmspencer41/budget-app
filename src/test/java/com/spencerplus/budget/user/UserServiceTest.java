package com.spencerplus.budget.user;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertFalse;
import static org.junit.jupiter.api.Assertions.assertSame;
import static org.junit.jupiter.api.Assertions.assertThrows;
import static org.junit.jupiter.api.Assertions.assertTrue;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.ArgumentMatchers.anyString;
import static org.mockito.ArgumentMatchers.eq;
import static org.mockito.Mockito.doThrow;
import static org.mockito.Mockito.never;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.when;

import java.util.Optional;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.extension.ExtendWith;
import org.mockito.ArgumentCaptor;
import org.mockito.Mock;
import org.mockito.junit.jupiter.MockitoExtension;
import org.springframework.dao.DataIntegrityViolationException;
import org.springframework.http.HttpStatus;
import org.springframework.security.crypto.password.PasswordEncoder;
import org.springframework.web.server.ResponseStatusException;
import com.spencerplus.budget.config.AccessService;

@ExtendWith(MockitoExtension.class)
class UserServiceTest {

	@Mock private UserRepository userRepository;
	@Mock private PasswordEncoder passwordEncoder;
	@Mock private AccessService accessService; // a mock: requireAdmin passes unless a test makes it throw

	private UserService service;
	private final String email = "test@example.com";

	@BeforeEach
	void setUp() {
		service = new UserService(userRepository, passwordEncoder, accessService);
	}

	private HttpStatus statusOf(ResponseStatusException e) {
		return HttpStatus.valueOf(e.getStatusCode().value());
	}

	// ---------- first run setup ----------

	@Test
	void firstAccountBecomesAdmin() {
		when(userRepository.count()).thenReturn(0L);
		when(userRepository.findByEmail(email)).thenReturn(Optional.empty());
		when(passwordEncoder.encode("secret")).thenReturn("hashed");
		when(userRepository.saveAndFlush(any())).thenAnswer(call -> call.getArgument(0));

		User admin = service.createFirstAdmin("Test", "User", email, "secret", null);
		assertTrue(admin.isAdmin());
	}

	@Test
	void setupIsRefusedOnceAccountsExist() {
		when(userRepository.count()).thenReturn(1L);

		ResponseStatusException e = assertThrows(ResponseStatusException.class,
				() -> service.createFirstAdmin("Test", "User", email, "secret", null));
		assertEquals(HttpStatus.CONFLICT, statusOf(e));
		verify(userRepository, never()).saveAndFlush(any());
	}

	// ---------- admin creating accounts ----------

	@Test
	void nonAdminCannotCreateAccounts() {
		doThrow(new ResponseStatusException(HttpStatus.FORBIDDEN, "Only the server admin can do that"))
				.when(accessService).requireAdmin();

		ResponseStatusException e = assertThrows(ResponseStatusException.class,
				() -> service.createUser("Test", "User", email, "secret", null));
		assertEquals(HttpStatus.FORBIDDEN, statusOf(e));
		verify(userRepository, never()).saveAndFlush(any());
	}

	@Test
	void adminCreatesNormalAccount() {
		when(userRepository.findByEmail(email)).thenReturn(Optional.empty());
		when(passwordEncoder.encode("secret")).thenReturn("hashed");
		when(userRepository.saveAndFlush(any())).thenAnswer(call -> call.getArgument(0));

		User created = service.createUser("Test", "User", "  Test@Example.COM ", "secret", null);
		assertFalse(created.isAdmin()); // only the first account is admin
		assertEquals(email, created.getEmail()); // trimmed and lowercased
		verify(passwordEncoder).encode("secret");
	}

	@Test
	void existingEmailIsConflict() {
		when(userRepository.findByEmail(email)).thenReturn(Optional.of(new User()));

		ResponseStatusException e = assertThrows(ResponseStatusException.class,
				() -> service.createUser("Test", "User", email, "secret", null));
		assertEquals(HttpStatus.CONFLICT, statusOf(e));
		verify(passwordEncoder, never()).encode(anyString()); // no wasted hashing
		verify(userRepository, never()).saveAndFlush(any());
	}

	@Test
	void constraintViolationOnSaveIsConflict() { // the race: check passed, but the insert hit the UNIQUE constraint
		when(userRepository.findByEmail(email)).thenReturn(Optional.empty());
		when(userRepository.saveAndFlush(any())).thenThrow(new DataIntegrityViolationException("duplicate"));

		ResponseStatusException e = assertThrows(ResponseStatusException.class,
				() -> service.createUser("Test", "User", email, "secret", null));
		assertEquals(HttpStatus.CONFLICT, statusOf(e));
	}

	@Test
	void passwordIsStoredHashed() {
		when(userRepository.findByEmail(email)).thenReturn(Optional.empty());
		when(passwordEncoder.encode("secret")).thenReturn("hashed");
		when(userRepository.saveAndFlush(any())).thenAnswer(call -> call.getArgument(0));

		service.createUser("Test", "User", email, "secret", null);
		ArgumentCaptor<User> saved = ArgumentCaptor.forClass(User.class);
		verify(userRepository).saveAndFlush(saved.capture());
		assertEquals("hashed", saved.getValue().getPasswordHash());
	}

	// ---------- login ----------

	@Test
	void unknownEmailIsUnauthorizedNotNotFound() {
		when(userRepository.findByEmail(email)).thenReturn(Optional.empty());

		ResponseStatusException e = assertThrows(ResponseStatusException.class,
				() -> service.login(email, "secret"));
		assertEquals(HttpStatus.UNAUTHORIZED, statusOf(e));
		verify(passwordEncoder).matches(eq("secret"), anyString()); // the dummy check ran, so timing matches
	}

	@Test
	void wrongPasswordIsUnauthorized() {
		User user = new User();
		user.setPasswordHash("stored-hash");
		when(userRepository.findByEmail(email)).thenReturn(Optional.of(user));
		when(passwordEncoder.matches("wrong", "stored-hash")).thenReturn(false);

		ResponseStatusException e = assertThrows(ResponseStatusException.class,
				() -> service.login(email, "wrong"));
		assertEquals(HttpStatus.UNAUTHORIZED, statusOf(e));
	}

	@Test
	void rightPasswordSignsIn() {
		User user = new User();
		user.setPasswordHash("stored-hash");
		when(userRepository.findByEmail(email)).thenReturn(Optional.of(user));
		when(passwordEncoder.matches("secret", "stored-hash")).thenReturn(true);

		assertSame(user, service.login(email, "secret"));
	}
}