package modules.platform;

import io.swagger.v3.oas.annotations.Operation;
import io.swagger.v3.oas.annotations.media.Schema;
import io.swagger.v3.oas.annotations.tags.Tag;
import java.util.Map;

import jakarta.validation.Valid;
import jakarta.validation.constraints.NotBlank;
import jakarta.validation.constraints.Size;
import org.springframework.boot.autoconfigure.condition.ConditionalOnProperty;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.RequestBody;
import org.springframework.web.bind.annotation.RestController;

import lombok.RequiredArgsConstructor;

@Tag(name = "Auth · Company invitation", description = "First sign-in of a new company administrator.")
@RestController
@RequiredArgsConstructor
@ConditionalOnProperty(name = "app.platform.enabled", havingValue = "true")
public class AdminInvitationController {
    private final CompanyOnboarding onboarding;

    @Schema(name = "InvitationAcceptance")
    public record Acceptance(@NotBlank @Size(min = 43, max = 43) String token,
                             @NotBlank @Size(min = 12, max = 72) String password) {}

    @Operation(summary = "Accept an invitation and set a password")
    @PostMapping("/api/auth/accept-admin-invite")
    public Map<String, String> accept(@Valid @RequestBody Acceptance acceptance) {
        return Map.of("companyCode", onboarding.accept(acceptance.token(), acceptance.password()));
    }
}
