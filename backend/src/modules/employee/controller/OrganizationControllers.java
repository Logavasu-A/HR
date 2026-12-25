package modules.employee.controller;

import io.swagger.v3.oas.annotations.tags.Tag;
import modules.admin.service.MasterRecycleBin;
import modules.admin.service.RecyclableMasterController;

import modules.employee.model.Branch;
import modules.employee.model.Department;
import modules.employee.model.Designation;
import modules.employee.repository.BranchRepo;
import modules.employee.repository.DepartmentRepo;
import modules.employee.repository.DesignationRepo;

import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RestController;


public class OrganizationControllers {

    @Tag(name = "Core · Branches", description = "Company locations.")
    @RestController
    @RequestMapping("/api/core/branches")
    public static class Branches extends RecyclableMasterController<Branch> {
        public Branches(BranchRepo repo, MasterRecycleBin bin) {
            super(repo, bin, MasterRecycleBin.Kind.BRANCH, "name", "description");
        }
    }

    @Tag(name = "Core · Departments", description = "Company departments.")
    @RestController
    @RequestMapping("/api/core/departments")
    public static class Departments extends RecyclableMasterController<Department> {
        public Departments(DepartmentRepo repo, MasterRecycleBin bin) {
            super(repo, bin, MasterRecycleBin.Kind.DEPARTMENT, "name", "description");
        }
    }

    @Tag(name = "Core · Designations", description = "Job titles.")
    @RestController
    @RequestMapping("/api/core/designations")
    public static class Designations extends RecyclableMasterController<Designation> {
        public Designations(DesignationRepo repo, MasterRecycleBin bin) {
            super(repo, bin, MasterRecycleBin.Kind.DESIGNATION, "name", "description");
        }
    }
}
