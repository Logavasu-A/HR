package modules.recruitment.repository;

import modules.recruitment.model.JobApplicant;

import java.util.Collection;
import java.util.Optional;

import jakarta.persistence.LockModeType;
import shared.common.SearchableRepository;
import org.springframework.data.jpa.repository.Query;
import org.springframework.data.domain.Page;
import org.springframework.data.domain.Pageable;
import org.springframework.data.jpa.repository.Lock;
import org.springframework.stereotype.Repository;

@Repository
public interface JobApplicantRepo extends SearchableRepository<JobApplicant> {
    @Query("""
            select a from JobApplicant a
            left join a.jobOpening j
            where locate(lower(:term), lower(concat(
                       a.name, ' ', coalesce(a.email, ''), ' ', coalesce(j.title, ''), ' ',
                       replace(cast(a.status as string), '_', ' '), ' ', coalesce(cast(a.rating as string), ''), ' ',
                       coalesce(cast(a.appliedOn as string), '')))) > 0
            """)
    Page<JobApplicant> search(String term, Pageable pageable);

    long countByStatusNotIn(Collection<JobApplicant.Status> statuses);

    @Lock(LockModeType.PESSIMISTIC_WRITE)
    Optional<JobApplicant> findOneById(Long id);
}
