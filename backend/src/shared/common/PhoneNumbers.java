package shared.common;

import java.util.Objects;
import java.util.regex.Pattern;

public final class PhoneNumbers {
    private static final Pattern TEN_DIGITS = Pattern.compile("[0-9]{10}");

    private PhoneNumbers() {}

    public static void validateChange(String previous, String phone) {
        if (!Objects.equals(previous, phone) && phone != null && !phone.isEmpty()
                && !TEN_DIGITS.matcher(phone).matches()) {
            throw ApiException.badRequest("Phone number must contain exactly 10 digits");
        }
    }
}
