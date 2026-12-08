package modules.payroll.repository;

import modules.payroll.model.SalaryComponent;

import shared.common.SearchableRepository;
import org.springframework.stereotype.Repository;

@Repository
public interface SalaryComponentRepo extends SearchableRepository<SalaryComponent> {
}
