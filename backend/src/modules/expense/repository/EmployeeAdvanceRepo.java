package modules.expense.repository;

import modules.expense.model.EmployeeAdvance;

import shared.common.SearchableRepository;
import org.springframework.stereotype.Repository;

@Repository
public interface EmployeeAdvanceRepo extends SearchableRepository<EmployeeAdvance> {
}
