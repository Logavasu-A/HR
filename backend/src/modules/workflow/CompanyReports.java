package modules.workflow;

import io.swagger.v3.oas.annotations.Operation;
import io.swagger.v3.oas.annotations.tags.Tag;
import java.time.LocalDate;
import java.time.temporal.ChronoUnit;
import java.util.List;
import java.util.Map;

import org.springframework.boot.autoconfigure.condition.ConditionalOnProperty;
import org.springframework.format.annotation.DateTimeFormat;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.transaction.annotation.Transactional;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.RequestParam;
import org.springframework.web.bind.annotation.RestController;
import modules.leave.service.LeaveService;
import shared.common.ApiException;
import shared.security.CurrentUser;

@Tag(name = "Reports", description = "Read-only company reports.")
@RestController
@ConditionalOnProperty(name = "app.workflows.enabled", havingValue = "true")
@Transactional(readOnly = true)
public class CompanyReports {
    private final JdbcTemplate jdbc;
    private final LeaveService leave;

    public CompanyReports(JdbcTemplate jdbc, LeaveService leave) {
        this.jdbc = jdbc;
        this.leave = leave;
    }

    @Operation(summary = "Attendance totals by date and status")
    @GetMapping("/api/attendance/report")
    public List<Map<String, Object>> attendance(@RequestParam @DateTimeFormat(iso = DateTimeFormat.ISO.DATE) LocalDate from,
                                                @RequestParam @DateTimeFormat(iso = DateTimeFormat.ISO.DATE) LocalDate to) {
        validateRange(from, to);
        return jdbc.queryForList("""
                select attendance_date as date,status,count(*) as records,coalesce(sum(working_hours),0) as hours
                from attendance where tenant_id=? and attendance_date between ? and ?
                group by attendance_date,status order by attendance_date desc,status
                """, CurrentUser.tenantId(), from, to);
    }

    @Operation(summary = "Find an employee for a report")
    @GetMapping({"/api/leave/report/employees", "/api/attendance/report/employees"})
    public List<Map<String, Object>> reportEmployees(@RequestParam(defaultValue = "") String search) {
        String term = search.strip();
        return jdbc.queryForList("""
                select id,employee_code,concat_ws(' ', first_name,last_name) as name from employee
                where tenant_id=? and deleted_at is null and strpos(lower(concat_ws(' ',employee_code,first_name,last_name)),lower(?))>0
                order by first_name,last_name,id limit 100
                """, CurrentUser.tenantId(), term);
    }

    @Operation(summary = "One employee's attendance history")
    @GetMapping("/api/attendance/report/employee-history")
    public List<Map<String, Object>> attendanceHistory(@RequestParam long employeeId,
            @RequestParam @DateTimeFormat(iso = DateTimeFormat.ISO.DATE) LocalDate from,
            @RequestParam @DateTimeFormat(iso = DateTimeFormat.ISO.DATE) LocalDate to) {
        validateRange(from, to);
        if (jdbc.queryForList("select id from employee where tenant_id=? and id=?",
                Long.class, CurrentUser.tenantId(), employeeId).isEmpty()) throw ApiException.notFound("Employee not found.");
        return jdbc.queryForList("""
                select attendance_date as date, status, in_time as check_in, out_time as check_out, working_hours as hours
                from attendance where tenant_id=? and employee_id=? and attendance_date between ? and ?
                order by attendance_date desc, id desc
                """, CurrentUser.tenantId(), employeeId, from, to);
    }

    private static void validateRange(LocalDate from, LocalDate to) {
        if (to.isBefore(from) || ChronoUnit.DAYS.between(from, to) > 365) {
            throw ApiException.badRequest("Choose a date range of at most 366 days.");
        }
    }

    @Operation(summary = "One employee's leave balances")
    @GetMapping("/api/leave/report")
    public List<LeaveService.Balance> leaveBalances(@RequestParam long employeeId,
            @RequestParam @DateTimeFormat(iso = DateTimeFormat.ISO.DATE) LocalDate date) {
        if (jdbc.queryForList("select id from employee where tenant_id=? and id=?",
                Long.class, CurrentUser.tenantId(), employeeId).isEmpty()) throw ApiException.notFound("Employee not found.");
        return leave.balances(employeeId, date);
    }

    @Operation(summary = "Headcount by department and branch")
    @GetMapping("/api/core/headcount-report")
    public List<Map<String, Object>> headcount(@RequestParam(defaultValue = "all") String status) {
        if (!List.of("all", "ACTIVE", "INACTIVE", "LEFT").contains(status)) {
            throw ApiException.badRequest("Choose a supported employee status.");
        }
        return jdbc.queryForList("""
                select coalesce(d.name,'Unassigned') as department,coalesce(b.name,'Unassigned') as branch,
                       e.status,count(*) as employees
                from employee e left join department d on d.id=e.department_id and d.tenant_id=e.tenant_id
                left join branch b on b.id=e.branch_id and b.tenant_id=e.tenant_id
                where e.tenant_id=? and e.deleted_at is null and (?='all' or e.status=?)
                group by d.name,b.name,e.status order by department,branch,e.status
                """, CurrentUser.tenantId(), status, status);
    }

    @Operation(summary = "Payroll totals for a year")
    @GetMapping("/api/payroll/report")
    public List<Map<String, Object>> payroll(@RequestParam int year) {
        if (year < 1900 || year > 2200) throw ApiException.badRequest("Choose a valid payroll year.");
        return jdbc.queryForList("""
                select r.period_year,r.period_month,r.status,r.slip_count,r.total_net,c.currency
                from payroll_run r join company c on c.id=r.tenant_id
                where r.tenant_id=? and r.period_year=?
                order by r.period_month desc
                """, CurrentUser.tenantId(), year);
    }
}
