package modules.expense.repository;

import modules.expense.model.ExpenseType;

import shared.common.SearchableRepository;
import org.springframework.stereotype.Repository;

@Repository
public interface ExpenseTypeRepo extends SearchableRepository<ExpenseType> {
}
