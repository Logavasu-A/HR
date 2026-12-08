package modules.recruitment.repository;

import modules.recruitment.model.Interview;

import shared.common.SearchableRepository;
import org.springframework.stereotype.Repository;

@Repository
public interface InterviewRepo extends SearchableRepository<Interview> {
}
