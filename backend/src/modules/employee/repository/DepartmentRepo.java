package modules.employee.repository;

import modules.employee.model.Department;

import shared.common.SearchableRepository;
import org.springframework.stereotype.Repository;

@Repository
public interface DepartmentRepo extends SearchableRepository<Department> {
}
