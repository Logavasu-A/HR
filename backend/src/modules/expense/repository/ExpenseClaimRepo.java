package modules.expense.repository;

import modules.expense.model.ExpenseClaim;

import java.util.List;

import org.springframework.data.domain.Page;
import org.springframework.data.domain.Pageable;
import shared.common.SearchableRepository;
import org.springframework.data.jpa.repository.Query;
import org.springframework.stereotype.Repository;

import shared.common.ApprovalStatus;

@Repository
public interface ExpenseClaimRepo extends SearchableRepository<ExpenseClaim> {
    @Query("""
            select c from ExpenseClaim c
            left join c.employee e
            where locate(lower(:term), lower(concat(
                       coalesce(e.employeeCode, ''), ' ', coalesce(e.firstName, ''), ' ',
                       coalesce(e.lastName, ''), ' ', cast(c.claimDate as string), ' ',
                       replace(cast(c.status as string), '_', ' '), ' ', coalesce(cast(c.totalAmount as string), ''), ' ',
                       coalesce(c.remarks, '')))) > 0
            """)
    Page<ExpenseClaim> search(String term, Pageable pageable);

    List<ExpenseClaim> findByEmployeeIdOrderByClaimDateDesc(Long employeeId);

    Page<ExpenseClaim> findByEmployeeIdOrderByClaimDateDesc(Long employeeId, Pageable pageable);

    long countByStatus(ApprovalStatus status);
}
