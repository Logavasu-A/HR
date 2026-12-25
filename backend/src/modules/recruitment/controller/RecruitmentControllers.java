package modules.recruitment.controller;

import io.swagger.v3.oas.annotations.Operation;
import io.swagger.v3.oas.annotations.tags.Tag;
import modules.recruitment.model.Interview;
import modules.recruitment.model.JobApplicant;
import modules.recruitment.model.JobOpening;
import modules.recruitment.repository.InterviewRepo;
import modules.recruitment.repository.JobApplicantRepo;
import modules.recruitment.repository.JobOpeningRepo;

import java.time.LocalDate;

import org.springframework.data.domain.Page;
import org.springframework.data.domain.Pageable;
import org.springframework.transaction.annotation.Transactional;
import org.springframework.web.bind.annotation.PathVariable;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.RequestBody;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RestController;

import shared.common.CrudController;
import shared.common.ApiException;
import shared.common.PhoneNumbers;
import modules.employee.model.Employee;
import modules.employee.service.EmployeeService;
import modules.notifications.service.NotificationService;

public class RecruitmentControllers {

    public record HireRequest(LocalDate dateOfJoining) {
    }

    @Tag(name = "Recruitment · Job Openings", description = "Vacancies.")
    @RestController
    @RequestMapping("/api/recruitment/openings")
    public static class Openings extends CrudController<JobOpening> {
        public Openings(JobOpeningRepo repo) {
            super(repo, "title", "department.name", "vacancies", "postedOn", "closesOn", "status");
        }

        @Override
        protected JobOpening doCreate(JobOpening body) {
            if (body.getPostedOn() == null) {
                body.setPostedOn(LocalDate.now());
            }
            if (body.getStatus() == null) {
                body.setStatus(JobOpening.Status.OPEN);
            }
            return repo.save(body);
        }
    }

    @Tag(name = "Recruitment · Applicants", description = "Candidates and hiring.")
    @RestController
    @RequestMapping("/api/recruitment/applicants")
    public static class Applicants extends CrudController<JobApplicant> {

        private final EmployeeService employeeService;
        private final JobApplicantRepo applicants;

        public Applicants(JobApplicantRepo repo, EmployeeService employeeService) {
            super(repo);
            this.applicants = repo;
            this.employeeService = employeeService;
        }

        @Override
        protected Page<JobApplicant> searchPage(String term, Pageable pageable) {
            return applicants.search(term, pageable);
        }

        @Override
        protected JobApplicant doCreate(JobApplicant body) {
            PhoneNumbers.validateChange(null, body.getPhone());
            if (body.getAppliedOn() == null) {
                body.setAppliedOn(LocalDate.now());
            }
            if (body.getStatus() == null) {
                body.setStatus(JobApplicant.Status.APPLIED);
            }
            return repo.save(body);
        }

        @Override
        protected JobApplicant doUpdate(JobApplicant existing, JobApplicant body) {
            PhoneNumbers.validateChange(existing.getPhone(), body.getPhone());
            return super.doUpdate(existing, body);
        }

        /** Turns the applicant into an employee record and marks the applicant as hired. */
        @Operation(summary = "Hire an applicant as an employee")
        @PostMapping("/{id}/hire")
        @Transactional
        public Employee hire(@PathVariable Long id, @RequestBody(required = false) HireRequest req) {
            JobApplicant applicant = applicants.findOneById(id)
                    .orElseThrow(() -> ApiException.notFound("Applicant not found"));
            if (applicant.getStatus() == JobApplicant.Status.HIRED) {
                throw ApiException.badRequest("This applicant is already hired");
            }
            String[] parts = applicant.getName().trim().split("\\s+", 2);
            Employee e = new Employee();
            e.setFirstName(parts[0]);
            e.setLastName(parts.length > 1 ? parts[1] : null);
            e.setEmail(applicant.getEmail());
            e.setPhone(applicant.getPhone());
            e.setDateOfJoining(req != null && req.dateOfJoining() != null ? req.dateOfJoining() : LocalDate.now());
            e.setStatus(Employee.Status.ACTIVE);
            e.setEmploymentType(Employee.EmploymentType.FULL_TIME);
            if (applicant.getJobOpening() != null) {
                e.setDepartment(applicant.getJobOpening().getDepartment());
                e.setDesignation(applicant.getJobOpening().getDesignation());
            }
            e = employeeService.create(e);
            applicant.setStatus(JobApplicant.Status.HIRED);
            repo.save(applicant);
            return e;
        }
    }

    @Tag(name = "Recruitment · Interviews", description = "Interview schedule and feedback.")
    @RestController
    @RequestMapping("/api/recruitment/interviews")
    public static class Interviews extends CrudController<Interview> {

        private final NotificationService notifications;
        private final EmployeeService employeeService;
        private final JobApplicantRepo applicants;

        public Interviews(InterviewRepo repo, NotificationService notifications,
                          EmployeeService employeeService, JobApplicantRepo applicants) {
            super(repo, "applicant.name", "scheduledAt", "interviewer.fullName", "mode", "rating", "status");
            this.notifications = notifications;
            this.employeeService = employeeService;
            this.applicants = applicants;
        }

        @Override
        protected Interview doCreate(Interview body) {
            if (body.getStatus() == null) {
                body.setStatus(Interview.Status.SCHEDULED);
            }
            Interview saved = repo.save(body);
            if (saved.getInterviewer() != null && saved.getInterviewer().getId() != null) {
                String applicantName = applicants.findById(saved.getApplicant().getId())
                        .map(JobApplicant::getName).orElse("an applicant");
                notifications.notifyEmployee(employeeService.get(saved.getInterviewer().getId()),
                        "Interview scheduled",
                        "You are the interviewer for " + applicantName
                                + (saved.getScheduledAt() == null ? "." : " on " + saved.getScheduledAt() + "."));
            }
            return saved;
        }
    }
}
