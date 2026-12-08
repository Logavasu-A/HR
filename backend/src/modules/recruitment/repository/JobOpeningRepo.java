package modules.recruitment.repository;

import modules.recruitment.model.JobOpening;

import java.util.List;

import shared.common.SearchableRepository;
import org.springframework.stereotype.Repository;

@Repository
public interface JobOpeningRepo extends SearchableRepository<JobOpening> {
    List<JobOpening> findByStatus(JobOpening.Status status);
}
