package modules.payroll.repository;

import modules.payroll.model.SalaryStructure;

import shared.common.SearchableRepository;
import org.springframework.stereotype.Repository;

@Repository
public interface SalaryStructureRepo extends SearchableRepository<SalaryStructure> {
}
