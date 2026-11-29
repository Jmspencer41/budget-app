package com.spencerplus.budget.user;

import java.time.LocalDate;
import java.util.Locale;
import java.util.Optional;
import org.springframework.dao.DataIntegrityViolationException;
import org.springframework.http.HttpStatus;
import org.springframework.security.crypto.password.PasswordEncoder;
import org.springframework.stereotype.Service;
import org.springframework.web.server.ResponseStatusException;
import com.spencerplus.budget.config.AccessService;

@Service
public class UserService {

    // A real BCrypt hash (cost 10) of a throwaway string. Checked when the email is unknown,
    // so that login takes as long as a wrong password and doesn't reveal which emails exist.
    private static final String DUMMY_HASH = "$2a$10$jlnVljSWGT5mbJpLkL/szeKNRZEU1oNIx1zdhApqTVsJedvmoSSxW";

    private final UserRepository userRepository;
    private final PasswordEncoder passwordEncoder;
    private final AccessService accessService;

    public UserService(UserRepository userRepository, PasswordEncoder passwordEncoder, AccessService accessService) {
        this.userRepository = userRepository;
        this.passwordEncoder = passwordEncoder;
        this.accessService = accessService;
    }

    /** True until the first account exists. */
    public boolean needsSetup() {
        return userRepository.count() == 0;
    }

    /**
     * First run only: the first account on a fresh server becomes the admin.
     * synchronized so two people opening a brand new server at once can't both become admin.
     */
    public synchronized User createFirstAdmin(String firstName, String lastName, String email, String rawPassword, LocalDate birthday) {
        if (!needsSetup()) {
            throw new ResponseStatusException(HttpStatus.CONFLICT, "This server is already set up");
        }
        return saveNewUser(firstName, lastName, email, rawPassword, birthday, true);
    }

    /** Admin only: adds a normal (not admin) account. */
    public User createUser(String firstName, String lastName, String email, String rawPassword, LocalDate birthday) {
        accessService.requireAdmin();
        return saveNewUser(firstName, lastName, email, rawPassword, birthday, false);
    }

    public User findByEmail(String email) {
        email = normalizeEmail(email);
        return userRepository.findByEmail(email)
            .orElseThrow(() -> new ResponseStatusException(HttpStatus.NOT_FOUND, "User not found"));
    }

    public User login(String email, String rawPassword) {
        Optional<User> found = userRepository.findByEmail(normalizeEmail(email));
        if (found.isEmpty()) {
            passwordEncoder.matches(rawPassword, DUMMY_HASH); // same work as a real check, result ignored
            throw new ResponseStatusException(HttpStatus.UNAUTHORIZED, "Invalid email or password");
        }
        User user = found.get();
        if (!passwordEncoder.matches(rawPassword, user.getPasswordHash())) {
            throw new ResponseStatusException(HttpStatus.UNAUTHORIZED, "Invalid email or password");
        }
        return user;
    }

    private User saveNewUser(String firstName, String lastName, String email, String rawPassword, LocalDate birthday, boolean admin) {
        email = normalizeEmail(email); // " Ada@Example.com" and "ada@example.com" are the same account

        if (userRepository.findByEmail(email).isPresent()) { // checked before hashing, since BCrypt is slow on purpose
            throw new ResponseStatusException(HttpStatus.CONFLICT, "An account with this email already exists");
        }

        User user = new User();
        user.setFirstName(firstName);
        user.setLastName(lastName);
        user.setEmail(email);
        user.setPasswordHash(passwordEncoder.encode(rawPassword));
        user.setBirthday(birthday);
        user.setAdmin(admin);
        try {
            return userRepository.saveAndFlush(user); // insert now, so a race on the UNIQUE email surfaces here
        } catch (DataIntegrityViolationException e) {
            throw new ResponseStatusException(HttpStatus.CONFLICT, "An account with this email already exists");
        }
    }

    /** Trimmed and lowercased, so stored emails and lookups always match. */
    private static String normalizeEmail(String email) {
        return email.trim().toLowerCase(Locale.ROOT); // ROOT: a Turkish locale would turn "I" into a dotless "ı"
    }
}