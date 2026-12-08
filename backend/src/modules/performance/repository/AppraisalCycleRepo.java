package modules.performance.repository;

import modules.performance.model.AppraisalCycle;

import shared.common.SearchableRepository;
import org.springframework.stereotype.Repository;

@Repository
public interface AppraisalCycleRepo extends SearchableRepository<AppraisalCycle> {
}
