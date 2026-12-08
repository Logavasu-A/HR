package modules.leave.controller;

import modules.admin.service.MasterRecycleBin;
import modules.admin.service.RecyclableMasterController;

import modules.leave.model.HolidayList;
import modules.leave.model.Holiday;
import modules.leave.model.LeaveAllocation;
import modules.leave.model.LeaveApplication;
import modules.leave.model.LeaveType;
import modules.leave.repository.HolidayListRepo;
import modules.leave.repository.LeaveAllocationRepo;
import modules.leave.repository.LeaveApplicationRepo;
import modules.leave.repository.LeaveTypeRepo;
import modules.leave.service.LeaveService;

import java.util.List;

import org.springframework.data.domain.Page;
import org.springframework.data.domain.Pageable;
import org.springframework.web.bind.annotation.PathVariable;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.RequestBody;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RestController;

import shared.common.CrudController;
import shared.common.CrudResourceController;
import shared.common.ChildRecordIds;
import shared.common.ApprovalStatus;
import shared.common.ApiException;

public class LeaveControllers {

    public record Decision(String remarks) {
    }

    @RestController
    @RequestMapping("/api/leave/holiday-lists")
    public static class HolidayLists extends CrudController<HolidayList> {
        public HolidayLists(HolidayListRepo repo) {
            super(repo, "name", "fromDate", "toDate", "weeklyOffs", "defaultList");
        }

        @Override
        protected HolidayList doCreate(HolidayList body) {
            ChildRecordIds.validate(body.getHolidays(), List.of(), Holiday::getId);
            return super.doCreate(body);
        }

        @Override
        protected HolidayList doUpdate(HolidayList existing, HolidayList body) {
            ChildRecordIds.validate(body.getHolidays(), existing.getHolidays(), Holiday::getId);
            return super.doUpdate(existing, body);
        }
    }

    @RestController
    @RequestMapping("/api/leave/types")
    public static class Types extends RecyclableMasterController<LeaveType> {
        public Types(LeaveTypeRepo repo, MasterRecycleBin bin) {
            super(repo, bin, MasterRecycleBin.Kind.LEAVE_TYPE, "name", "maxDaysPerYear", "carryForward", "unpaid", "allowNegative");
        }
    }

    @RestController
    @RequestMapping("/api/leave/allocations")
    public static class Allocations extends CrudController<LeaveAllocation> {
        public Allocations(LeaveAllocationRepo repo) {
            super(repo, "employee.fullName", "leaveType.name", "fromDate", "toDate", "days");
        }

        @Override
        protected LeaveAllocation doCreate(LeaveAllocation body) {
            check(body);
            return repo.save(body);
        }

        @Override
        protected LeaveAllocation doUpdate(LeaveAllocation existing, LeaveAllocation body) {
            check(body);
            return repo.save(body);
        }

        private static void check(LeaveAllocation a) {
            if (a.getToDate().isBefore(a.getFromDate())) {
                throw ApiException.badRequest("To date cannot be before from date");
            }
        }
    }

    @RestController
    @RequestMapping("/api/leave/applications")
    public static class Applications extends CrudResourceController<LeaveApplication> {

        private final LeaveApplicationRepo applications;
        private final LeaveService service;

        public Applications(LeaveApplicationRepo repo, LeaveService service) {
            super(repo);
            this.applications = repo;
            this.service = service;
        }

        @Override
        protected Page<LeaveApplication> searchPage(String term, Pageable pageable) {
            return applications.search(term, pageable);
        }

        @Override
        protected LeaveApplication doCreate(LeaveApplication body) {
            if (body.getEmployee() == null || body.getEmployee().getId() == null) {
                throw ApiException.badRequest("Choose an employee");
            }
            return service.apply(body.getEmployee().getId(), body);
        }

        @Override
        protected void doDelete(LeaveApplication existing) {
            if (existing.getStatus() == ApprovalStatus.APPROVED) {
                throw ApiException.badRequest("Cancel the approved application before deleting it");
            }
            repo.delete(existing);
        }

        @PostMapping("/{id}/approve")
        public LeaveApplication approve(@PathVariable Long id, @RequestBody(required = false) Decision d) {
            return service.decide(id, true, d == null ? null : d.remarks());
        }

        @PostMapping("/{id}/reject")
        public LeaveApplication reject(@PathVariable Long id, @RequestBody(required = false) Decision d) {
            return service.decide(id, false, d == null ? null : d.remarks());
        }

        @PostMapping("/{id}/cancel")
        public LeaveApplication cancel(@PathVariable Long id) {
            return service.cancel(id, null);
        }
    }
}
