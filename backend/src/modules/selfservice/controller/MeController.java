package modules.selfservice.controller;

import io.swagger.v3.oas.annotations.Operation;
import io.swagger.v3.oas.annotations.tags.Tag;
import java.time.LocalDate;
import java.time.YearMonth;
import java.util.List;
import org.springframework.data.domain.Sort;

import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PathVariable;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.RequestBody;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RequestParam;
import org.springframework.web.bind.annotation.RestController;

import shared.common.ApiException;
import shared.common.ListSearch;
import shared.common.PageResponse;
import modules.attendance.model.Attendance;
import modules.attendance.repository.AttendanceRepo;
import modules.attendance.service.AttendanceService;
import modules.employee.model.Employee;
import modules.employee.service.EmployeeService;
import modules.expense.model.ExpenseClaim;
import modules.expense.model.ExpenseType;
import modules.expense.repository.ExpenseTypeRepo;
import modules.expense.repository.ExpenseClaimRepo;
import modules.expense.service.ExpenseService;
import modules.leave.model.LeaveApplication;
import modules.leave.model.LeaveType;
import modules.leave.repository.LeaveTypeRepo;
import modules.leave.repository.LeaveApplicationRepo;
import modules.leave.service.LeaveService;
import modules.payroll.model.PayrollRun;
import modules.payroll.repository.SalarySlipRepo;
import modules.performance.model.Appraisal;
import modules.performance.model.Goal;
import modules.performance.repository.GoalRepo;
import modules.performance.repository.AppraisalRepo;
import shared.security.CurrentUser;

import lombok.RequiredArgsConstructor;

/** Self-service: every endpoint here works on the signed-in user's own employee record only. */
@Tag(name = "Self-service · My records", description = "Your own profile, leave, attendance, pay, expenses and reviews.")
@RestController
@RequestMapping("/api/me")
@RequiredArgsConstructor
public class MeController {

    private final EmployeeService employeeService;
    private final LeaveService leaveService;
    private final LeaveApplicationRepo leaveApplications;
    private final AttendanceService attendanceService;
    private final AttendanceRepo attendance;
    private final SalarySlipRepo slips;
    private final ExpenseService expenseService;
    private final ExpenseClaimRepo claims;
    private final GoalRepo goals;
    private final AppraisalRepo appraisals;
    private final LeaveTypeRepo leaveTypeRepo;
    private final ExpenseTypeRepo expenseTypeRepo;

    public record ProgressRequest(Integer progress) {
    }

    public record SelfRatingRequest(java.math.BigDecimal selfRating) {
    }

    @Operation(summary = "My employee profile")
    @GetMapping("/profile")
    public Employee profile() {
        return employeeService.get(CurrentUser.employeeId());
    }

    // ---- lookups for the self-service forms (no module permission needed) ----

    @Operation(summary = "Leave types to choose from")
    @GetMapping("/leave-types")
    public List<LeaveType> leaveTypes() {
        return leaveTypeRepo.findAll();
    }

    @Operation(summary = "Expense types to choose from")
    @GetMapping("/expense-types")
    public List<ExpenseType> expenseTypes() {
        return expenseTypeRepo.findAll();
    }

    // ---- leave ----

    @Operation(summary = "My leave applications")
    @GetMapping("/leaves")
    public Object leaves(@RequestParam(required = false) Integer page,
                         @RequestParam(defaultValue = "20") int size,
                         @RequestParam(defaultValue = "") String q) {
        Long empId = CurrentUser.employeeId();
        String term = ListSearch.term(q);
        if (page != null) {
            if (!term.isEmpty()) {
                var filter = ListSearch.<LeaveApplication>forEmployee(empId).and(
                        ListSearch.matches(term, "leaveType.name", "fromDate", "toDate", "totalDays", "reason", "status", "remarks"));
                return PageResponse.of(leaveApplications.findAll(filter,
                        PageResponse.pageable(page, size, Sort.by(Sort.Direction.DESC, "fromDate", "id"))));
            }
            return PageResponse.of(leaveApplications.findByEmployeeIdOrderByFromDateDesc(
                    empId, PageResponse.pageable(page, size)));
        }
        return leaveApplications.findByEmployeeIdOrderByFromDateDesc(empId);
    }

    @Operation(summary = "Apply for leave")
    @PostMapping("/leaves")
    public LeaveApplication applyLeave(@RequestBody LeaveApplication body) {
        return leaveService.apply(CurrentUser.employeeId(), body);
    }

    @Operation(summary = "Cancel my leave")
    @PostMapping("/leaves/{id}/cancel")
    public LeaveApplication cancelLeave(@PathVariable Long id) {
        return leaveService.cancel(id, CurrentUser.employeeId());
    }

    @Operation(summary = "My leave balance")
    @GetMapping("/leave-balance")
    public List<LeaveService.Balance> leaveBalance() {
        return leaveService.balances(CurrentUser.employeeId(), LocalDate.now());
    }

    // ---- attendance ----

    @Operation(summary = "My attendance for a month")
    @GetMapping("/attendance")
    public Object attendance(@RequestParam(required = false) Integer year,
                             @RequestParam(required = false) Integer month,
                             @RequestParam(required = false) Integer page,
                             @RequestParam(defaultValue = "20") int size,
                             @RequestParam(defaultValue = "") String q) {
        LocalDate today = LocalDate.now();
        YearMonth ym = AttendanceService.reportPeriod(
                year == null ? today.getYear() : year, month == null ? today.getMonthValue() : month);
        Long empId = CurrentUser.employeeId();
        String term = ListSearch.term(q);
        if (page != null) {
            if (!term.isEmpty()) {
                var filter = ListSearch.<Attendance>forEmployee(empId)
                        .and((root, query, cb) -> cb.between(root.<LocalDate>get("attendanceDate"), ym.atDay(1), ym.atEndOfMonth()))
                        .and(ListSearch.matches(term, "attendanceDate", "status", "inTime", "outTime", "workingHours", "remarks"));
                return PageResponse.of(attendance.findAll(filter,
                        PageResponse.pageable(page, size, Sort.by("attendanceDate", "id"))));
            }
            return PageResponse.of(attendance.findByEmployeeIdAndAttendanceDateBetweenOrderByAttendanceDate(
                    empId, ym.atDay(1), ym.atEndOfMonth(), PageResponse.pageable(page, size)));
        }
        return attendance.findByEmployeeIdAndAttendanceDateBetweenOrderByAttendanceDate(
                empId, ym.atDay(1), ym.atEndOfMonth());
    }

    @Operation(summary = "Today's attendance")
    @GetMapping("/attendance/today")
    public Attendance today() {
        return attendance.findByEmployeeIdAndAttendanceDate(CurrentUser.employeeId(), LocalDate.now()).orElse(null);
    }

    @Operation(summary = "Check in")
    @PostMapping("/check-in")
    public Attendance checkIn() {
        return attendanceService.checkIn(CurrentUser.employeeId());
    }

    @Operation(summary = "Check out")
    @PostMapping("/check-out")
    public Attendance checkOut() {
        return attendanceService.checkOut(CurrentUser.employeeId());
    }

    // ---- payslips ----

    @Operation(summary = "My payslips")
    @GetMapping("/payslips")
    public Object payslips(@RequestParam(required = false) Integer page,
                           @RequestParam(defaultValue = "20") int size) {
        Long empId = CurrentUser.employeeId();
        if (page != null) {
            return PageResponse.of(slips.findByEmployeeIdAndStatusOrderByPeriodYearDescPeriodMonthDesc(
                    empId, PayrollRun.Status.SUBMITTED, PageResponse.pageable(page, size)));
        }
        return slips.findByEmployeeIdAndStatusOrderByPeriodYearDescPeriodMonthDesc(
                empId, PayrollRun.Status.SUBMITTED);
    }

    // ---- expenses ----

    @Operation(summary = "My expense claims")
    @GetMapping("/expenses")
    public Object expenses(@RequestParam(required = false) Integer page,
                           @RequestParam(defaultValue = "20") int size,
                           @RequestParam(defaultValue = "") String q) {
        Long empId = CurrentUser.employeeId();
        String term = ListSearch.term(q);
        if (page != null) {
            if (!term.isEmpty()) {
                var filter = ListSearch.<ExpenseClaim>forEmployee(empId).and(
                        ListSearch.matches(term, "claimDate", "totalAmount", "remarks", "status"));
                return PageResponse.of(claims.findAll(filter,
                        PageResponse.pageable(page, size, Sort.by(Sort.Direction.DESC, "claimDate", "id"))));
            }
            return PageResponse.of(claims.findByEmployeeIdOrderByClaimDateDesc(
                    empId, PageResponse.pageable(page, size)));
        }
        return claims.findByEmployeeIdOrderByClaimDateDesc(empId);
    }

    @Operation(summary = "Submit an expense claim")
    @PostMapping("/expenses")
    public ExpenseClaim submitExpense(@RequestBody ExpenseClaim body) {
        return expenseService.submit(CurrentUser.employeeId(), body);
    }

    // ---- performance ----

    @Operation(summary = "My goals")
    @GetMapping("/goals")
    public Object goals(@RequestParam(required = false) Integer page,
                        @RequestParam(defaultValue = "20") int size,
                        @RequestParam(defaultValue = "") String q) {
        Long empId = CurrentUser.employeeId();
        String term = ListSearch.term(q);
        if (page != null) {
            if (!term.isEmpty()) {
                var filter = ListSearch.<Goal>forEmployee(empId).and(
                        ListSearch.matches(term, "title", "cycle.name", "weightage", "progress", "status"));
                return PageResponse.of(goals.findAll(filter,
                        PageResponse.pageable(page, size, Sort.by(Sort.Direction.DESC, "id"))));
            }
            return PageResponse.of(goals.findByEmployeeIdOrderByIdDesc(
                    empId, PageResponse.pageable(page, size)));
        }
        return goals.findByEmployeeIdOrderByIdDesc(empId);
    }

    @Operation(summary = "Update goal progress")
    @PostMapping("/goals/{id}/progress")
    public Goal updateProgress(@PathVariable Long id, @RequestBody ProgressRequest req) {
        Goal goal = goals.findById(id).orElseThrow(() -> ApiException.notFound("Goal not found"));
        if (!goal.getEmployee().getId().equals(CurrentUser.employeeId())) {
            throw ApiException.forbidden("This is not your goal");
        }
        if (req.progress() == null || req.progress() < 0 || req.progress() > 100) {
            throw ApiException.badRequest("Progress must be between 0 and 100");
        }
        goal.setProgress(req.progress());
        if (req.progress() == 100) {
            goal.setStatus(Goal.Status.COMPLETED);
        } else if (req.progress() > 0 && goal.getStatus() == Goal.Status.OPEN) {
            goal.setStatus(Goal.Status.IN_PROGRESS);
        }
        return goals.save(goal);
    }

    @Operation(summary = "My appraisals")
    @GetMapping("/appraisals")
    public Object appraisals(@RequestParam(required = false) Integer page,
                             @RequestParam(defaultValue = "20") int size,
                             @RequestParam(defaultValue = "") String q) {
        Long empId = CurrentUser.employeeId();
        String term = ListSearch.term(q);
        if (page != null) {
            if (!term.isEmpty()) {
                var filter = ListSearch.<Appraisal>forEmployee(empId).and(
                        ListSearch.matches(term, "cycle.name", "selfRating", "managerRating", "finalScore", "feedback", "status"));
                return PageResponse.of(appraisals.findAll(filter,
                        PageResponse.pageable(page, size, Sort.by(Sort.Direction.DESC, "id"))));
            }
            return PageResponse.of(appraisals.findByEmployeeIdOrderByIdDesc(
                    empId, PageResponse.pageable(page, size)));
        }
        return appraisals.findByEmployeeIdOrderByIdDesc(empId);
    }

    @Operation(summary = "Rate my own appraisal")
    @PostMapping("/appraisals/{id}/self-rating")
    public Appraisal selfRate(@PathVariable Long id, @RequestBody SelfRatingRequest req) {
        Appraisal a = appraisals.findById(id).orElseThrow(() -> ApiException.notFound("Appraisal not found"));
        if (!a.getEmployee().getId().equals(CurrentUser.employeeId())) {
            throw ApiException.forbidden("This is not your appraisal");
        }
        if (a.getStatus() == Appraisal.Status.FINALIZED) {
            throw ApiException.badRequest("This appraisal is already finalized");
        }
        if (req.selfRating() == null || req.selfRating().compareTo(java.math.BigDecimal.ONE) < 0
                || req.selfRating().compareTo(java.math.BigDecimal.valueOf(5)) > 0) {
            throw ApiException.badRequest("Rating must be between 1 and 5");
        }
        a.setSelfRating(req.selfRating());
        if (a.getStatus() == Appraisal.Status.DRAFT) {
            a.setStatus(Appraisal.Status.SELF_REVIEWED);
        }
        return appraisals.save(a);
    }
}
