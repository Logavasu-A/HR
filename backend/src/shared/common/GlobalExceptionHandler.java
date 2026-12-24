package shared.common;

import jakarta.persistence.EntityNotFoundException;
import java.util.Map;
import java.util.stream.Collectors;

import org.springframework.dao.DataIntegrityViolationException;
import org.springframework.http.HttpStatus;
import org.springframework.http.ResponseEntity;
import org.springframework.orm.jpa.JpaObjectRetrievalFailureException;
import org.springframework.http.converter.HttpMessageNotReadableException;
import org.springframework.web.bind.MethodArgumentNotValidException;
import org.springframework.web.bind.annotation.ExceptionHandler;
import org.springframework.web.bind.annotation.RestControllerAdvice;

@RestControllerAdvice
public class GlobalExceptionHandler {

    @ExceptionHandler(ApiException.class)
    public ResponseEntity<Map<String, String>> handleApi(ApiException e) {
        return ResponseEntity.status(e.getStatus()).body(Map.of("message", e.getMessage()));
    }

    @ExceptionHandler(MethodArgumentNotValidException.class)
    public ResponseEntity<Map<String, String>> handleValidation(MethodArgumentNotValidException e) {
        String msg = e.getBindingResult().getFieldErrors().stream()
                // Whole-record rules (@AssertTrue) are full sentences; their method name means nothing to a user.
                .map(f -> "AssertTrue".equals(f.getCode())
                        ? Character.toUpperCase(f.getDefaultMessage().charAt(0)) + f.getDefaultMessage().substring(1)
                        : f.getField() + " " + f.getDefaultMessage())
                .collect(Collectors.joining(", "));
        return ResponseEntity.badRequest().body(Map.of("message", msg.isEmpty() ? "Invalid input" : msg));
    }

    public static final String DELETED_EMPLOYEE =
            "This employee has been deleted. Restore them from the Recycle Bin first.";

    @ExceptionHandler(HttpMessageNotReadableException.class)
    public ResponseEntity<Map<String, String>> handleUnreadable(HttpMessageNotReadableException e) {
        return ResponseEntity.badRequest().body(Map.of("message", "The request could not be read. Check dates and numbers."));
    }

    @ExceptionHandler(DataIntegrityViolationException.class)
    public ResponseEntity<Map<String, String>> handleIntegrity(DataIntegrityViolationException e) {
        // Raised by the reject_deleted_employee database trigger (V16); only its fixed sentence is passed on.
        String cause = String.valueOf(e.getMostSpecificCause().getMessage());
        String message = cause.contains(DELETED_EMPLOYEE)
                ? DELETED_EMPLOYEE
                : "This record duplicates an existing one or is still used by other records.";
        return ResponseEntity.status(HttpStatus.CONFLICT).body(Map.of("message", message));
    }

    @ExceptionHandler({JpaObjectRetrievalFailureException.class, EntityNotFoundException.class})
    public ResponseEntity<Map<String, String>> handleMissingRelatedRecord() {
        return ResponseEntity.status(HttpStatus.NOT_FOUND).body(Map.of("message", "Related record not found."));
    }
}
