package modules.attendance.repository;

import modules.attendance.model.ShiftType;

import shared.common.SearchableRepository;
import org.springframework.stereotype.Repository;

@Repository
public interface ShiftTypeRepo extends SearchableRepository<ShiftType> {
}
