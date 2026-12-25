package modules.employee.controller;

import io.swagger.v3.oas.annotations.Operation;
import io.swagger.v3.oas.annotations.tags.Tag;
import modules.employee.model.Employee;
import modules.employee.repository.EmployeeRepo;
import modules.employee.service.EmployeeBankService;
import modules.employee.service.EmployeeService;

import java.util.List;

import jakarta.servlet.http.HttpServletRequest;
import jakarta.validation.Valid;
import org.springframework.data.domain.Page;
import org.springframework.data.domain.Pageable;
import org.springframework.http.CacheControl;
import org.springframework.http.ResponseEntity;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PathVariable;
import org.springframework.web.bind.annotation.PutMapping;
import org.springframework.web.bind.annotation.RequestBody;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RestController;

import shared.common.CrudController;
import shared.common.ApiException;
import shared.common.PhoneNumbers;

@Tag(name = "Core · Employees", description = "Employee records and protected banking details.")
@RestController
@RequestMapping("/api/core/employees")
public class EmployeeController extends CrudController<Employee> {

    private final EmployeeRepo employees;
    private final EmployeeService service;
    private final EmployeeBankService banking;

    public EmployeeController(EmployeeRepo repo, EmployeeService service, EmployeeBankService banking) {
        super(repo);
        this.employees = repo;
        this.service = service;
        this.banking = banking;
    }

    @Override
    protected Page<Employee> searchPage(String term, Pageable pageable) {
        return employees.search(term, pageable);
    }

    @Override
    protected Page<Employee> findPage(Pageable pageable) {
        return employees.findByDeletedAtIsNull(pageable);
    }

    @Override
    protected List<Employee> findAll() {
        return employees.findByDeletedAtIsNull(defaultSort());
    }

    @Override
    protected Employee load(Long id) {
        return service.get(id);
    }

    @Override
    protected void doDelete(Employee existing) {
        service.recycle(existing.getId());
    }

    @Operation(summary = "Read an employee's bank details")
    @GetMapping("/{id}/bank-details")
    public ResponseEntity<EmployeeBankService.Details> bankDetails(@PathVariable long id, HttpServletRequest request) {
        var details = banking.read(id, request.getRequestURI(), request.getRemoteAddr());
        return ResponseEntity.ok().cacheControl(CacheControl.noStore()).body(details);
    }

    @Operation(summary = "Update an employee's bank details")
    @PutMapping("/{id}/bank-details")
    public ResponseEntity<Void> updateBankDetails(@PathVariable long id,
                                                   @Valid @RequestBody EmployeeBankService.Details details,
                                                   HttpServletRequest request) {
        banking.update(id, details, request.getRequestURI(), request.getRemoteAddr());
        return ResponseEntity.noContent().build();
    }

    @Override
    protected Employee doCreate(Employee body) {
        PhoneNumbers.validateChange(null, body.getPhone());
        return service.create(body);
    }

    @Override
    protected Employee doUpdate(Employee existing, Employee body) {
        PhoneNumbers.validateChange(existing.getPhone(), body.getPhone());
        if (body.getEmployeeCode() == null || body.getEmployeeCode().isBlank()) {
            body.setEmployeeCode(existing.getEmployeeCode());
        }
        if (body.getReportsTo() != null && existing.getId().equals(body.getReportsTo().getId())) {
            throw ApiException.badRequest("An employee cannot report to themselves");
        }
        if (body.getStatus() == null) {
            body.setStatus(existing.getStatus());
        }
        return repo.save(body);
    }
}
