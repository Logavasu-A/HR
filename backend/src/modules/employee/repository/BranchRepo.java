package modules.employee.repository;

import modules.employee.model.Branch;

import shared.common.SearchableRepository;
import org.springframework.stereotype.Repository;

@Repository
public interface BranchRepo extends SearchableRepository<Branch> {
}
