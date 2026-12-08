package modules.leave.repository;

import modules.leave.model.LeaveAllocation;

import java.util.List;

import shared.common.SearchableRepository;
import org.springframework.stereotype.Repository;

@Repository
public interface LeaveAllocationRepo extends SearchableRepository<LeaveAllocation> {
    List<LeaveAllocation> findByEmployeeId(Long employeeId);
}
