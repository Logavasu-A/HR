package modules.employee.repository;

import modules.employee.model.Employee;

import java.util.List;

import shared.common.SearchableRepository;
import org.springframework.data.jpa.repository.Query;
import org.springframework.data.domain.Page;
import org.springframework.data.domain.Pageable;
import org.springframework.data.domain.Sort;
import org.springframework.stereotype.Repository;

@Repository
public interface EmployeeRepo extends SearchableRepository<Employee> {
    @Query("""
            select e from Employee e
            left join e.department d left join e.designation j
            where e.deletedAt is null and locate(lower(:term), lower(concat(
                       coalesce(e.employeeCode, ''), ' ', e.firstName, ' ',
                       coalesce(e.lastName, ''), ' ', coalesce(d.name, ''), ' ', coalesce(j.name, ''), ' ',
                       cast(e.dateOfJoining as string), ' ', replace(cast(e.status as string), '_', ' ')))) > 0
            """)
    Page<Employee> search(String term, Pageable pageable);

    boolean existsByEmployeeCode(String employeeCode);

    /** Employees that have not been moved to the Recycle Bin. */
    Page<Employee> findByDeletedAtIsNull(Pageable pageable);

    List<Employee> findByDeletedAtIsNull(Sort sort);

    List<Employee> findByDeletedAtIsNull();

    List<Employee> findByStatusAndDeletedAtIsNull(Employee.Status status);
}
