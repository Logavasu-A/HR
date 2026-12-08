package modules.admin.repository;

import modules.admin.model.AuditLog;

import java.util.List;

import shared.common.SearchableRepository;
import org.springframework.stereotype.Repository;

@Repository
public interface AuditLogRepo extends SearchableRepository<AuditLog> {
    List<AuditLog> findTop500ByOrderByAtDesc();

}
