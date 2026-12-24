package modules.employee.model;

import com.fasterxml.jackson.annotation.JsonIgnore;

import java.time.LocalDate;
import java.time.OffsetDateTime;

import com.fasterxml.jackson.annotation.JsonIgnoreProperties;
import shared.common.BaseEntity;
import modules.leave.model.HolidayList;
import jakarta.persistence.Column;
import jakarta.persistence.Entity;
import jakarta.persistence.EnumType;
import jakarta.persistence.Enumerated;
import jakarta.persistence.JoinColumn;
import jakarta.persistence.ManyToOne;
import jakarta.persistence.Table;
import jakarta.validation.constraints.NotBlank;
import jakarta.validation.constraints.NotNull;
import jakarta.validation.constraints.Email;
import jakarta.validation.constraints.Size;
import jakarta.validation.constraints.AssertTrue;
import lombok.Getter;
import lombok.Setter;
import org.hibernate.annotations.NotFound;
import org.hibernate.annotations.NotFoundAction;

@Entity
@Table(name = "employee")
@Getter
@Setter
public class Employee extends BaseEntity {

    public enum Status {
        ACTIVE, INACTIVE, LEFT
    }

    public enum Gender {
        MALE, FEMALE, OTHER
    }

    public enum EmploymentType {
        FULL_TIME, PART_TIME, CONTRACT, INTERN
    }

    /** Generated as EMP-0001, EMP-0002, ... when left blank. */
    private String employeeCode;

    @NotBlank
    private String firstName;

    private String lastName;
    @Email
    @Size(max = 160)
    private String email;
    private String phone;

    @Enumerated(EnumType.STRING)
    private Gender gender;

    private LocalDate dateOfBirth;

    @NotNull
    private LocalDate dateOfJoining;

    private LocalDate relievingDate;

    @Enumerated(EnumType.STRING)
    private Status status = Status.ACTIVE;

    @Enumerated(EnumType.STRING)
    private EmploymentType employmentType;

    @ManyToOne
    @JoinColumn(name = "department_id")
    private Department department;

    @ManyToOne
    @JoinColumn(name = "designation_id")
    private Designation designation;

    @ManyToOne
    @JoinColumn(name = "branch_id")
    private Branch branch;

    @ManyToOne
    @JoinColumn(name = "reports_to_id")
    @NotFound(action = NotFoundAction.IGNORE) // RLS can hide the reporting manager from a scoped reader.
    @JsonIgnoreProperties({"reportsTo", "holidayList", "department", "designation", "branch",
            "address", "dateOfBirth", "gender", "phone"})
    private Employee reportsTo;

    @ManyToOne
    @JoinColumn(name = "holiday_list_id")
    @JsonIgnoreProperties({"holidays"})
    private HolidayList holidayList;

    private String address;

    /** Set only by the Recycle Bin; a normal save never changes these. */
    @JsonIgnore
    @Column(insertable = false, updatable = false)
    private OffsetDateTime deletedAt;

    @JsonIgnore
    @Column(insertable = false, updatable = false)
    private String deletedBy;

    public String getFullName() {
        String first = firstName == null ? "" : firstName;
        String last = lastName == null ? "" : lastName;
        return (first + " " + last).trim();
    }

    public static final int MINIMUM_JOINING_AGE = 18;

    /** A birth date is optional; when given, it must make the employee old enough on the day they join. */
    @JsonIgnore
    @AssertTrue(message = "the employee must be at least " + MINIMUM_JOINING_AGE + " years old on the joining date")
    public boolean isOldEnoughToJoin() {
        return dateOfBirth == null || dateOfJoining == null
                || !dateOfBirth.plusYears(MINIMUM_JOINING_AGE).isAfter(dateOfJoining);
    }

    @JsonIgnore
    @AssertTrue(message = "joining date must follow birth date and relieving date must follow joining date")
    public boolean isEmploymentDatesValid() {
        return dateOfJoining == null || ((dateOfBirth == null || !dateOfJoining.isBefore(dateOfBirth))
                && (relievingDate == null || !relievingDate.isBefore(dateOfJoining)));
    }
}
