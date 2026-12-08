package modules.leave.repository;

import modules.leave.model.LeaveType;

import shared.common.SearchableRepository;
import org.springframework.stereotype.Repository;

@Repository
public interface LeaveTypeRepo extends SearchableRepository<LeaveType> {
}
