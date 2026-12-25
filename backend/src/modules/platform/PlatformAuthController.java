package modules.platform;

import io.swagger.v3.oas.annotations.Operation;
import io.swagger.v3.oas.annotations.media.Schema;
import io.swagger.v3.oas.annotations.tags.Tag;
import java.util.Map;

import jakarta.validation.Valid;
import jakarta.validation.constraints.NotBlank;
import jakarta.validation.constraints.Size;
import lombok.RequiredArgsConstructor;
import org.springframework.beans.factory.ObjectProvider;
import org.springframework.boot.autoconfigure.condition.ConditionalOnProperty;
import org.springframework.http.HttpStatus;
import org.springframework.security.core.annotation.AuthenticationPrincipal;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.RequestBody;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RestController;
import shared.common.ApiException;

@Tag(name = "Platform · Session", description = "Platform owner sign-in.")
@RestController
@RequestMapping("/api/platform")
@RequiredArgsConstructor
@ConditionalOnProperty(name = "app.platform.enabled", havingValue = "true")
public class PlatformAuthController {
    private final PlatformAuth auth;
    private final ObjectProvider<OwnerWorkspaces> workspaces;
    private final ObjectProvider<PlatformControlTower> controlTower;

    @Schema(name = "PlatformLogin")
    public record Login(@NotBlank @Size(max = 80) String username, @NotBlank @Size(max = 72) String password) {}

    @Operation(summary = "Sign in and get a platform token")
    @PostMapping("/auth/login")
    public Map<String, Object> login(@Valid @RequestBody Login credentials) {
        String token = auth.login(credentials.username(), credentials.password());
        if (token == null) throw new ApiException(HttpStatus.UNAUTHORIZED, "Invalid username or password");

        return Map.of("token", token);
    }

    @Operation(summary = "Current platform session")
    @GetMapping("/session")
    public Map<String, Object> session(@AuthenticationPrincipal PlatformAuth.Owner owner) {
        boolean global = owner.role() == PlatformRole.GLOBAL_SUPER_ADMIN;
        return Map.of(
                "username", owner.username(),
                "role", owner.role(),
                "adminView", global && workspaces.getIfAvailable() != null,
                "controlTower", global && controlTower.getIfAvailable() != null,
                "accessCenter", auth.rbacEnabled() && (global || owner.role() == PlatformRole.SECURITY_ADMINISTRATOR));
    }

    @Operation(summary = "End the platform session")
    @PostMapping("/logout")
    public void logout(@AuthenticationPrincipal PlatformAuth.Owner owner) {
        auth.logout(owner);
    }
}
