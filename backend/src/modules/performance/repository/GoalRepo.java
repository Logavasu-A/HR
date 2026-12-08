package modules.performance.repository;

import modules.performance.model.Goal;

import java.util.List;

import org.springframework.data.domain.Page;
import org.springframework.data.domain.Pageable;
import shared.common.SearchableRepository;
import org.springframework.stereotype.Repository;

@Repository
public interface GoalRepo extends SearchableRepository<Goal> {
    List<Goal> findByEmployeeIdOrderByIdDesc(Long employeeId);

    Page<Goal> findByEmployeeIdOrderByIdDesc(Long employeeId, Pageable pageable);
}
