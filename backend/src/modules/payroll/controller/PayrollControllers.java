package modules.payroll.controller;

import io.swagger.v3.oas.annotations.Operation;
import io.swagger.v3.oas.annotations.tags.Tag;
import modules.payroll.model.PayrollRun;
import modules.payroll.model.SalaryAssignment;
import modules.payroll.model.SalaryComponent;
import modules.payroll.model.SalaryStructure;
import modules.payroll.model.SalaryStructureLine;
import modules.payroll.repository.PayrollRunRepo;
import modules.payroll.repository.SalaryAssignmentRepo;
import modules.payroll.repository.SalaryComponentRepo;
import modules.payroll.repository.SalarySlipRepo;
import modules.payroll.repository.SalaryStructureRepo;
import modules.payroll.service.PayrollService;

import java.util.List;

import org.springframework.web.bind.annotation.DeleteMapping;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PathVariable;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.RequestBody;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RequestParam;
import org.springframework.web.bind.annotation.RestController;

import shared.common.CrudController;
import shared.common.ChildRecordIds;
import shared.common.ApiException;
import shared.common.PageResponse;

public class PayrollControllers {

    public record RunRequest(Integer year, Integer month) {
    }

    @Tag(name = "Payroll · Salary Components", description = "Earnings and deductions.")
    @RestController
    @RequestMapping("/api/payroll/components")
    public static class Components extends CrudController<SalaryComponent> {
        public Components(SalaryComponentRepo repo) {
            super(repo, "name", "abbr", "type", "dependsOnPaymentDays");
        }
    }

    @Tag(name = "Payroll · Salary Structures", description = "How components make up a salary.")
    @RestController
    @RequestMapping("/api/payroll/structures")
    public static class Structures extends CrudController<SalaryStructure> {
        public Structures(SalaryStructureRepo repo) {
            super(repo, "name", "active", "lines.length");
        }

        @Override
        protected SalaryStructure doCreate(SalaryStructure body) {
            ChildRecordIds.validate(body.getLines(), List.of(), SalaryStructureLine::getId);
            return super.doCreate(body);
        }

        @Override
        protected SalaryStructure doUpdate(SalaryStructure existing, SalaryStructure body) {
            ChildRecordIds.validate(body.getLines(), existing.getLines(), SalaryStructureLine::getId);
            return super.doUpdate(existing, body);
        }
    }

    @Tag(name = "Payroll · Salary Assignments", description = "Each employee's structure and base amount.")
    @RestController
    @RequestMapping("/api/payroll/assignments")
    public static class Assignments extends CrudController<SalaryAssignment> {
        public Assignments(SalaryAssignmentRepo repo) {
            super(repo, "employee.fullName", "structure.name", "baseAmount", "fromDate");
        }
    }

    @Tag(name = "Payroll · Runs", description = "Monthly payroll calculation and salary slips.")
    @RestController
    @RequestMapping("/api/payroll/runs")
    public static class Runs {

        private final PayrollRunRepo runs;
        private final SalarySlipRepo slips;
        private final PayrollService service;

        public Runs(PayrollRunRepo runs, SalarySlipRepo slips, PayrollService service) {
            this.runs = runs;
            this.slips = slips;
            this.service = service;
        }

        @Operation(summary = "List payroll runs")
        @GetMapping
        public Object list(@RequestParam(required = false) Integer page,
                           @RequestParam(defaultValue = "20") int size) {
            if (page != null) {
                return PageResponse.of(runs.findAllByOrderByPeriodYearDescPeriodMonthDesc(PageResponse.pageable(page, size)));
            }
            return runs.findAllByOrderByPeriodYearDescPeriodMonthDesc();
        }

        /** Calculates draft slips for the month; safe to repeat until the run is submitted. */
        @Operation(summary = "Calculate draft slips for a month")
        @PostMapping
        public PayrollRun run(@RequestBody RunRequest req) {
            if (req.year() == null || req.month() == null) {
                throw ApiException.badRequest("Year and month are required");
            }
            return service.run(req.year(), req.month());
        }

        @Operation(summary = "List salary slips of a run")
        @GetMapping("/{id}/slips")
        public Object slips(@PathVariable Long id,
                            @RequestParam(required = false) Integer page,
                            @RequestParam(defaultValue = "20") int size) {
            if (page != null) {
                return PageResponse.of(slips.findByRunIdOrderByEmployeeEmployeeCode(id, PageResponse.pageable(page, size)));
            }
            return slips.findByRunIdOrderByEmployeeEmployeeCode(id);
        }

        @Operation(summary = "Submit (finalize) a payroll run")
        @PostMapping("/{id}/submit")
        public PayrollRun submit(@PathVariable Long id) {
            return service.submit(id);
        }

        @Operation(summary = "Delete a payroll run")
        @DeleteMapping("/{id}")
        public void delete(@PathVariable Long id) {
            service.deleteRun(id);
        }
    }
}
