package modules.attendance.controller;

import io.swagger.v3.oas.annotations.Operation;
import io.swagger.v3.oas.annotations.tags.Tag;
import modules.admin.service.MasterRecycleBin;
import modules.admin.service.RecyclableMasterController;

import modules.attendance.model.Attendance;
import modules.attendance.model.ShiftType;
import modules.attendance.repository.AttendanceRepo;
import modules.attendance.repository.ShiftTypeRepo;
import modules.attendance.service.AttendanceService;

import java.time.LocalDate;
import java.util.List;
import java.util.Map;

import org.springframework.data.domain.Page;
import org.springframework.data.domain.Pageable;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RequestParam;
import org.springframework.web.bind.annotation.RestController;

import shared.common.CrudController;
import shared.common.PageResponse;

public class AttendanceControllers {

    @Tag(name = "Attendance · Shifts", description = "Shift timings and grace minutes.")
    @RestController
    @RequestMapping("/api/attendance/shifts")
    public static class Shifts extends RecyclableMasterController<ShiftType> {
        public Shifts(ShiftTypeRepo repo, MasterRecycleBin bin) {
            super(repo, bin, MasterRecycleBin.Kind.SHIFT, "name", "startTime", "endTime", "graceMinutes");
        }
    }

    @Tag(name = "Attendance · Records", description = "Daily attendance marks. Lists cover the last two months and the coming month.")
    @RestController
    @RequestMapping("/api/attendance/records")
    public static class Records extends CrudController<Attendance> {

        private final AttendanceRepo attendance;
        private final AttendanceService service;

        public Records(AttendanceRepo repo, AttendanceService service) {
            super(repo);
            this.attendance = repo;
            this.service = service;
        }

        /** The last two months and anything already marked for the coming month. */
        @Override
        protected List<Attendance> findAll() {
            LocalDate today = LocalDate.now();
            return attendance.findByAttendanceDateBetweenOrderByAttendanceDateDesc(
                    today.minusMonths(2), today.plusMonths(1));
        }

        @Override
        protected Page<Attendance> findPage(Pageable pageable) {
            LocalDate today = LocalDate.now();
            return attendance.findByAttendanceDateBetweenOrderByAttendanceDateDesc(
                    today.minusMonths(2), today.plusMonths(1),
                    PageResponse.pageable(pageable.getPageNumber(), pageable.getPageSize()));
        }

        @Override
        protected Page<Attendance> searchPage(String term, Pageable pageable) {
            LocalDate today = LocalDate.now();
            return attendance.search(today.minusMonths(2), today.plusMonths(1), term,
                    PageResponse.pageable(pageable.getPageNumber(), pageable.getPageSize()));
        }

        @Override
        protected Attendance doCreate(Attendance body) {
            return service.mark(body);
        }

        @Override
        protected Attendance doUpdate(Attendance existing, Attendance body) {
            return service.updateMark(existing, body);
        }
    }

    @Tag(name = "Attendance · Summary", description = "Monthly totals per employee.")
    @RestController
    @RequestMapping("/api/attendance/summary")
    public static class Summary {

        private final AttendanceService service;

        public Summary(AttendanceService service) {
            this.service = service;
        }

        @Operation(summary = "Monthly attendance summary")
        @GetMapping
        public Map<String, Object> get(@RequestParam(required = false) Integer year,
                                       @RequestParam(required = false) Integer month) {
            LocalDate now = LocalDate.now();
            int y = year != null ? year : now.getYear();
            int m = month != null ? month : now.getMonthValue();
            return service.monthlySummary(y, m);
        }
    }
}
