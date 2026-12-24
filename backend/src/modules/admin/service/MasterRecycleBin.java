package modules.admin.service;

import java.time.OffsetDateTime;
import java.util.List;
import java.util.stream.Collectors;
import java.util.stream.Stream;

import lombok.RequiredArgsConstructor;
import org.springframework.dao.DataIntegrityViolationException;
import org.springframework.data.domain.PageImpl;
import org.springframework.http.HttpStatus;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;
import shared.common.ApiException;
import shared.common.PageResponse;
import shared.security.CurrentUser;

@Service
@RequiredArgsConstructor
public class MasterRecycleBin {
    public static final String READ = "recycle-bin:read";
    public static final String RESTORE = "recycle-bin:restore";

    public enum Kind {
        BRANCH("branch", "Branches", "employees"),
        DEPARTMENT("department", "Departments", "employees or job openings"),
        DESIGNATION("designation", "Designations", "employees or job openings"),
        SHIFT("shift_type", "Shift types", "attendance records"),
        LEAVE_TYPE("leave_type", "Leave types", "leave applications or allocations"),
        EXPENSE_TYPE("expense_type", "Expense types", "expense claim lines"),
        EMPLOYEE("employee", "Employees", "other records"),
        USER("company_user", "Users", "other records");

        private final String table;
        private final String label;
        private final String references;

        Kind(String table, String label, String references) {
            this.table = table;
            this.label = label;
            this.references = references;
        }
    }

    public record Entry(Kind kind, String module, long id, String name, String code,
                        String deletedBy, OffsetDateTime deletedAt) {}

    private final JdbcTemplate jdbc;

    /** A deleted login is switched off and signed out before it goes to the Recycle Bin. */
    @Transactional
    public void recycleUser(long id) {
        var tenant = CurrentUser.tenantId();
        jdbc.update("update company_user set active = false where tenant_id = ? and id = ? and deleted_at is null", tenant, id);
        jdbc.update("delete from company_session where tenant_id = ? and user_id = ?", tenant, id);
        recycle(Kind.USER, id);
    }

    @Transactional
    public void recycle(Kind kind, long id) {
        int changed;
        try {
            changed = jdbc.update("update " + kind.table
                            + " set deleted_at = clock_timestamp(), deleted_by = ?"
                            + " where tenant_id = ? and id = ? and deleted_at is null",
                    CurrentUser.usernameOrSystem(), CurrentUser.tenantId(), id);
        } catch (DataIntegrityViolationException failure) {
            throw new ApiException(HttpStatus.CONFLICT,
                    "This record is still referenced by " + kind.references + " and cannot be moved to the Recycle Bin.");
        }
        requireChanged(changed);
        audit(kind, id, "SOFT_DELETE", "DELETE");
    }

    public PageResponse<Entry> list(Kind kind, int page, int size) {
        var paging = PageResponse.pageable(page, size);
        var types = kind == null ? List.of(Kind.values()) : List.of(kind);
        String source = types.stream().map(type -> """
                select '%s' as kind, id,
                       coalesce(to_jsonb(m)->>'name', to_jsonb(m)->>'username', concat_ws(' ', to_jsonb(m)->>'first_name', to_jsonb(m)->>'last_name')) as name,
                       coalesce(to_jsonb(m)->>'code', to_jsonb(m)->>'employee_code') as code, deleted_by, deleted_at
                from %s m where tenant_id = ? and deleted_at is not null
                """.formatted(type.name(), type.table)).collect(Collectors.joining(" union all "));
        var parameters = types.stream().map(type -> CurrentUser.tenantId()).toArray();
        long total = jdbc.queryForObject("select count(*) from (" + source + ") entries", Long.class, parameters);
        var pageParameters = Stream.concat(Stream.of(parameters),
                Stream.of(paging.getPageSize(), paging.getOffset())).toArray();
        var results = jdbc.query("select * from (" + source + ") entries order by deleted_at desc, kind, id desc limit ? offset ?",
                (rs, row) -> {
                    Kind type = Kind.valueOf(rs.getString("kind"));
                    return new Entry(type, type.label, rs.getLong("id"), rs.getString("name"), rs.getString("code"),
                            rs.getString("deleted_by"), rs.getObject("deleted_at", OffsetDateTime.class));
                }, pageParameters);
        return PageResponse.of(new PageImpl<>(results, paging, total));
    }

    @Transactional
    public void restore(Kind kind, long id) {
        int changed = jdbc.update("update " + kind.table + " set deleted_at = null, deleted_by = null"
                + " where tenant_id = ? and id = ? and deleted_at is not null", CurrentUser.tenantId(), id);
        requireChanged(changed);
        audit(kind, id, "RESTORE_MASTER", "POST");
    }

    private static void requireChanged(int changed) {
        if (changed != 1) throw ApiException.notFound("Record not found");
    }

    private void audit(Kind kind, long id, String action, String method) {
        jdbc.update("""
                insert into audit_log (tenant_id, username, action, method, path, status, at)
                values (?, ?, ?, ?, ?, 200, localtimestamp)
                """, CurrentUser.tenantId(), CurrentUser.usernameOrSystem(), action, method,
                "/api/recycle-bin/" + kind.name() + "/" + id);
    }
}
