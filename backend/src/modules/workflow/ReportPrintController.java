package modules.workflow;

import io.swagger.v3.oas.annotations.Operation;
import io.swagger.v3.oas.annotations.tags.Tag;
import jakarta.servlet.http.HttpServletRequest;
import lombok.RequiredArgsConstructor;
import modules.admin.model.AuditLog;
import modules.admin.repository.AuditLogRepo;
import org.springframework.http.CacheControl;
import org.springframework.http.ResponseEntity;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.RestController;
import shared.security.CurrentUser;

import java.util.Map;

@Tag(name = "Reports · Printing", description = "Records that a report is about to be printed.")
@RestController
@RequiredArgsConstructor
public class ReportPrintController {
    private final AuditLogRepo audit;

    @Operation(summary = "Prepare and audit a report print")
    @GetMapping("/api/{module:core|attendance|leave|expense|payroll}/print-preview")
    public ResponseEntity<Map<String, Boolean>> prepare(HttpServletRequest request) {
        var entry = AuditLog.of(CurrentUser.usernameOrSystem(), "PREPARE_REPORT_PRINT",
                "GET", request.getServletPath(), 200, request.getRemoteAddr());
        audit.save(entry);
        return ResponseEntity.ok().cacheControl(CacheControl.noStore()).body(Map.of("ready", true));
    }
}
