package modules.leave.repository;

import modules.leave.model.LeaveApplication;

import java.time.LocalDate;
import java.util.Collection;
import java.util.List;

import org.springframework.data.domain.Page;
import org.springframework.data.domain.Pageable;
import shared.common.SearchableRepository;
import org.springframework.data.jpa.repository.Query;
import org.springframework.stereotype.Repository;

import shared.common.ApprovalStatus;

@Repository
public interface LeaveApplicationRepo extends SearchableRepository<LeaveApplication> {
    @Query("""
            select a from LeaveApplication a
            left join a.employee e left join a.leaveType l
            where locate(lower(:term), lower(concat(
                       coalesce(e.employeeCode, ''), ' ', coalesce(e.firstName, ''), ' ',
                       coalesce(e.lastName, ''), ' ', coalesce(l.name, ''), ' ',
                       cast(a.fromDate as string), ' ', cast(a.toDate as string), ' ',
                       replace(cast(a.status as string), '_', ' '), ' ', cast(a.totalDays as string), ' ',
                       coalesce(a.reason, '')))) > 0
            """)
    Page<LeaveApplication> search(String term, Pageable pageable);

    List<LeaveApplication> findByEmployeeIdOrderByFromDateDesc(Long employeeId);

    Page<LeaveApplication> findByEmployeeIdOrderByFromDateDesc(Long employeeId, Pageable pageable);

    List<LeaveApplication> findByEmployeeIdAndStatusIn(Long employeeId, Collection<ApprovalStatus> statuses);

    /** Applications with the given status that overlap the date range. */
    List<LeaveApplication> findByStatusAndFromDateLessThanEqualAndToDateGreaterThanEqual(
            ApprovalStatus status, LocalDate rangeEnd, LocalDate rangeStart);

    List<LeaveApplication> findByStatusAndFromDateGreaterThanEqual(ApprovalStatus status, LocalDate fromDate);

    long countByStatus(ApprovalStatus status);
}
