package modules.admin.repository;

import modules.admin.model.AppUser;

import java.util.Optional;

import shared.common.SearchableRepository;
import org.springframework.stereotype.Repository;

@Repository
public interface UserRepo extends SearchableRepository<AppUser> {
    Optional<AppUser> findFirstByEmployeeId(Long employeeId);
}
