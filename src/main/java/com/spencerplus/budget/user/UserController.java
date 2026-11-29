package com.spencerplus.budget.user;

import jakarta.validation.Valid;
import jakarta.validation.constraints.NotBlank;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.RequestBody;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RequestParam;
import org.springframework.web.bind.annotation.RestController;
import com.spencerplus.budget.config.JwtService;

@RestController
@RequestMapping("/api/users")
public class UserController {

    private final UserService userService;
    private final JwtService jwtService;

    public UserController(UserService userService, JwtService jwtService) {
        this.userService = userService;
        this.jwtService = jwtService;
    }

    /** Open. Whether this server still needs its first (admin) account. */
    @GetMapping("/setup")
    public SetupStatusResponse setupStatus() {
        return new SetupStatusResponse(userService.needsSetup());
    }

    /** Open, but only works while there are no accounts. Creates the admin and signs them in. */
    @PostMapping("/setup")
    public AuthResponse setup(@Valid @RequestBody CreateUserRequest request) {
        User admin = userService.createFirstAdmin(
            request.firstName(), request.lastName(), request.email(), request.password(), request.birthday()
        );
        return AuthResponse.of(jwtService.issue(admin.getId()), admin);
    }

    /** Admin only. Creates a normal account; the admin stays signed in as themselves. */
    @PostMapping
    public UserResponse createUser(@Valid @RequestBody CreateUserRequest request) {
        User user = userService.createUser(
            request.firstName(), request.lastName(), request.email(), request.password(), request.birthday()
        );
        return UserResponse.fromEntity(user);
    }

    @GetMapping("/by-email")
    public UserLookupResponse findByEmail(@RequestParam String email) {
        return UserLookupResponse.fromEntity(userService.findByEmail(email));
    }

    @PostMapping("/login")
    public AuthResponse login(@Valid @RequestBody LoginRequest request) {
        User user = userService.login(request.email(), request.password());
        return AuthResponse.of(jwtService.issue(user.getId()), user);
    }

    public record LoginRequest(@NotBlank String email, @NotBlank String password) {}
}