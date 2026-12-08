package modules.leave.repository;

import modules.leave.model.HolidayList;

import java.util.Optional;

import shared.common.SearchableRepository;
import org.springframework.stereotype.Repository;

@Repository
public interface HolidayListRepo extends SearchableRepository<HolidayList> {
    Optional<HolidayList> findFirstByDefaultListTrue();
}
