package modules.admin.repository;

import modules.admin.model.AppUser;

import java.util.Optional;

import shared.common.SearchableRepository;
import org.springframework.stereotype.Repository;

@Repository
public interface UserRepo extends SearchableRepository<AppUser> {
    /** The login of an employee, ignoring logins in the Recycle Bin. */
    Optional<AppUser> findFirstByEmployeeIdAndDeletedAtIsNull(Long employeeId);

    boolean existsByUsernameIgnoreCaseAndDeletedAtIsNotNull(String username);
}
