package modules.recruitment.model;

import java.math.BigDecimal;
import java.time.LocalDate;

import shared.common.BaseEntity;

import jakarta.persistence.Entity;
import jakarta.persistence.EnumType;
import jakarta.persistence.Enumerated;
import jakarta.persistence.JoinColumn;
import jakarta.persistence.ManyToOne;
import jakarta.persistence.Table;
import jakarta.validation.constraints.NotBlank;
import jakarta.validation.constraints.Email;
import jakarta.validation.constraints.Size;
import jakarta.validation.constraints.Min;
import jakarta.validation.constraints.Max;
import jakarta.validation.constraints.PositiveOrZero;
import lombok.Getter;
import lombok.Setter;

@Entity
@Table(name = "job_applicant")
@Getter
@Setter
public class JobApplicant extends BaseEntity {

    public enum Status {
        APPLIED, SHORTLISTED, INTERVIEW, OFFERED, HIRED, REJECTED
    }

    @ManyToOne
    @JoinColumn(name = "job_opening_id")
    private JobOpening jobOpening;

    @NotBlank
    private String name;

    @Email
    @Size(max = 160)
    private String email;
    private String phone;
    private String source;
    private String resumeUrl;

    @Enumerated(EnumType.STRING)
    private Status status = Status.APPLIED;

    @Min(1)
    @Max(5)
    private Integer rating;

    private LocalDate appliedOn;

    @PositiveOrZero
    private BigDecimal offeredCtc;

    private String notes;
}
