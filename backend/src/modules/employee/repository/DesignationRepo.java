package modules.employee.repository;

import modules.employee.model.Designation;

import shared.common.SearchableRepository;
import org.springframework.stereotype.Repository;

@Repository
public interface DesignationRepo extends SearchableRepository<Designation> {
}
