package modules.recruitment.model;

import com.fasterxml.jackson.annotation.JsonIgnore;

import java.time.LocalDate;

import shared.common.BaseEntity;
import modules.employee.model.Department;
import modules.employee.model.Designation;

import jakarta.persistence.Entity;
import jakarta.persistence.EnumType;
import jakarta.persistence.Enumerated;
import jakarta.persistence.JoinColumn;
import jakarta.persistence.ManyToOne;
import jakarta.persistence.Table;
import jakarta.validation.constraints.NotBlank;
import jakarta.validation.constraints.Min;
import jakarta.validation.constraints.AssertTrue;
import lombok.Getter;
import lombok.Setter;

@Entity
@Table(name = "job_opening")
@Getter
@Setter
public class JobOpening extends BaseEntity {

    public enum Status {
        OPEN, ON_HOLD, CLOSED
    }

    @NotBlank
    private String title;

    @ManyToOne
    @JoinColumn(name = "department_id")
    private Department department;

    @ManyToOne
    @JoinColumn(name = "designation_id")
    private Designation designation;

    @Min(0)
    private Integer vacancies;

    private String description;

    @Enumerated(EnumType.STRING)
    private Status status = Status.OPEN;

    private LocalDate postedOn;

    private LocalDate closesOn;

    @JsonIgnore
    @AssertTrue(message = "closing date cannot be before the posting date")
    public boolean isDateRangeValid() {
        return postedOn == null || closesOn == null || !closesOn.isBefore(postedOn);
    }
}
