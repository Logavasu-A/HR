package modules.employee.service;

import modules.employee.model.Employee;
import modules.employee.repository.EmployeeRepo;

import java.util.Objects;

import modules.admin.service.MasterRecycleBin;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;

import shared.common.ApiException;
import shared.common.GlobalExceptionHandler;
import shared.security.CurrentUser;

@Service
public class EmployeeService {

    private final EmployeeRepo employees;
    private final JdbcTemplate jdbc;
    private final MasterRecycleBin bin;

    public EmployeeService(EmployeeRepo employees, JdbcTemplate jdbc, MasterRecycleBin bin) {
        this.employees = employees;
        this.jdbc = jdbc;
        this.bin = bin;
    }

    /** Moves an employee to the Recycle Bin and switches off their login. History is kept. */
    @Transactional
    public void recycle(long id) {
        if (Objects.equals(CurrentUser.get().employeeId(), id)) {
            throw ApiException.badRequest("You cannot delete your own employee record");
        }
        var tenant = CurrentUser.tenantId();
        if (Boolean.TRUE.equals(jdbc.queryForObject(
                "select exists(select 1 from employee where tenant_id = ? and reports_to_id = ? and deleted_at is null)",
                Boolean.class, tenant, id))) {
            throw ApiException.badRequest("Other employees report to this person. Change their manager first.");
        }
        bin.recycle(MasterRecycleBin.Kind.EMPLOYEE, id);
        jdbc.update("update company_user set active = false where tenant_id = ? and employee_id = ?", tenant, id);
        jdbc.update("delete from company_session s using company_user u where s.tenant_id = ? and u.tenant_id = s.tenant_id"
                + " and u.id = s.user_id and u.employee_id = ?", tenant, id);
    }

    public Employee get(Long id) {
        Employee employee = employees.findById(id)
                .orElseThrow(() -> ApiException.notFound("Employee " + id + " not found"));
        if (employee.getDeletedAt() != null) {
            throw ApiException.notFound(GlobalExceptionHandler.DELETED_EMPLOYEE);
        }
        return employee;
    }

    @Transactional
    public Employee create(Employee e) {
        if (e.getEmployeeCode() == null || e.getEmployeeCode().isBlank()) {
            e.setEmployeeCode(nextCode());
        } else if (employees.existsByEmployeeCode(e.getEmployeeCode())) {
            throw ApiException.badRequest("Employee code " + e.getEmployeeCode() + " is already used");
        }
        if (e.getStatus() == null) {
            e.setStatus(Employee.Status.ACTIVE);
        }
        return employees.save(e);
    }

    private String nextCode() {
        long n = employees.count() + 1;
        String code = String.format("EMP-%04d", n);
        while (employees.existsByEmployeeCode(code)) {
            n++;
            code = String.format("EMP-%04d", n);
        }
        return code;
    }
}
