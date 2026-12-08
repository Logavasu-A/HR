package modules.payroll.repository;

import modules.payroll.model.SalaryAssignment;

import java.util.List;

import shared.common.SearchableRepository;
import org.springframework.stereotype.Repository;

@Repository
public interface SalaryAssignmentRepo extends SearchableRepository<SalaryAssignment> {
    List<SalaryAssignment> findByEmployeeIdOrderByFromDateDesc(Long employeeId);
}
