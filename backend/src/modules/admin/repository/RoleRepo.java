package modules.admin.repository;

import modules.admin.model.Role;

import shared.common.SearchableRepository;
import org.springframework.stereotype.Repository;

@Repository
public interface RoleRepo extends SearchableRepository<Role> {
}
