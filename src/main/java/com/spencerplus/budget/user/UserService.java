package com.spencerplus.budget.user;

import java.time.LocalDate;
import java.util.Locale;
import java.util.Optional;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.dao.DataIntegrityViolationException;
import org.springframework.http.HttpStatus;
import org.springframework.security.crypto.password.PasswordEncoder;
import org.springframework.stereotype.Service;
import org.springframework.web.server.ResponseStatusException;

@Service
public class UserService {

    // A real BCrypt hash (cost 10) of a throwaway string. Checked when the email is unknown,
    // so that login takes as long as a wrong password and doesn't reveal which emails exist.
    private static final String DUMMY_HASH = "$2a$10$jlnVljSWGT5mbJpLkL/szeKNRZEU1oNIx1zdhApqTVsJedvmoSSxW";

    private final UserRepository userRepository;
    private final PasswordEncoder passwordEncoder;
    private final boolean allowSignup;

    public UserService(UserRepository userRepository, PasswordEncoder passwordEncoder,
            @Value("${budget.allow-signup}") boolean allowSignup) {
        this.userRepository = userRepository;
        this.passwordEncoder = passwordEncoder;
        this.allowSignup = allowSignup;
    }

    public User createUser(String firstName, String lastName, String email, String rawPassword, LocalDate birthday) {
        if (!allowSignup) { // set ALLOW_SIGNUP=false once everyone has an account
            throw new ResponseStatusException(HttpStatus.FORBIDDEN, "Signups are turned off on this server");
        }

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
        try {
            return userRepository.saveAndFlush(user); // insert now, so a race on the UNIQUE email surfaces here
        } catch (DataIntegrityViolationException e) {
            throw new ResponseStatusException(HttpStatus.CONFLICT, "An account with this email already exists");
        }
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

    /** Trimmed and lowercased, so stored emails and lookups always match. */
    private static String normalizeEmail(String email) {
        return email.trim().toLowerCase(Locale.ROOT); // ROOT: a Turkish locale would turn "I" into a dotless "ı"
    }
}
