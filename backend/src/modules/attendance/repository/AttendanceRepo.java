package modules.attendance.repository;

import modules.attendance.model.Attendance;

import java.time.LocalDate;
import java.util.List;
import java.util.Optional;

import org.springframework.data.domain.Page;
import org.springframework.data.domain.Pageable;
import shared.common.SearchableRepository;
import org.springframework.data.jpa.repository.Query;
import org.springframework.stereotype.Repository;

@Repository
public interface AttendanceRepo extends SearchableRepository<Attendance> {
    @Query("""
            select a from Attendance a
            left join a.employee e
            where a.attendanceDate between :from and :to and locate(lower(:term), lower(concat(
                       coalesce(e.employeeCode, ''), ' ', coalesce(e.firstName, ''), ' ',
                       coalesce(e.lastName, ''), ' ', cast(a.attendanceDate as string), ' ',
                       replace(cast(a.status as string), '_', ' '), ' ', coalesce(cast(a.workingHours as string), ''), ' ',
                       coalesce(cast(a.inTime as string), ''), ' ', coalesce(cast(a.outTime as string), ''), ' ',
                       coalesce(a.remarks, '')))) > 0
            order by a.attendanceDate desc, a.id desc
            """)
    Page<Attendance> search(LocalDate from, LocalDate to, String term, Pageable pageable);

    Optional<Attendance> findByEmployeeIdAndAttendanceDate(Long employeeId, LocalDate date);

    List<Attendance> findByAttendanceDate(LocalDate date);

    List<Attendance> findByAttendanceDateBetweenOrderByAttendanceDateDesc(LocalDate from, LocalDate to);

    Page<Attendance> findByAttendanceDateBetweenOrderByAttendanceDateDesc(LocalDate from, LocalDate to, Pageable pageable);

    List<Attendance> findByEmployeeIdAndAttendanceDateBetweenOrderByAttendanceDate(
            Long employeeId, LocalDate from, LocalDate to);

    Page<Attendance> findByEmployeeIdAndAttendanceDateBetweenOrderByAttendanceDate(
            Long employeeId, LocalDate from, LocalDate to, Pageable pageable);
}
