package shared.security;

import java.nio.charset.StandardCharsets;
import shared.common.ApiException;

public final class PasswordPolicy {
    private PasswordPolicy() {}

    public static void validateCompanyUserPassword(String password) {
        if (password == null || password.isBlank() || password.length() < 8) {
            throw ApiException.badRequest("Password must be at least 8 characters");
        }
        if (password.getBytes(StandardCharsets.UTF_8).length > 72) {
            throw ApiException.badRequest("Password must be at most 72 UTF-8 bytes");
        }
    }
}
