package modules.performance.repository;

import modules.performance.model.Appraisal;

import java.util.List;

import org.springframework.data.domain.Page;
import org.springframework.data.domain.Pageable;
import shared.common.SearchableRepository;
import org.springframework.stereotype.Repository;

@Repository
public interface AppraisalRepo extends SearchableRepository<Appraisal> {
    List<Appraisal> findByEmployeeIdOrderByIdDesc(Long employeeId);

    Page<Appraisal> findByEmployeeIdOrderByIdDesc(Long employeeId, Pageable pageable);
}
