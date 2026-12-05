package modules.expense.model;

import java.math.BigDecimal;
import java.time.LocalDate;

import shared.common.BaseEntity;
import shared.common.ApprovalStatus;
import modules.employee.model.Employee;

import jakarta.persistence.Entity;
import jakarta.persistence.EnumType;
import jakarta.persistence.Enumerated;
import jakarta.persistence.JoinColumn;
import jakarta.persistence.ManyToOne;
import jakarta.persistence.Table;
import jakarta.validation.constraints.NotNull;
import jakarta.validation.constraints.DecimalMin;
import lombok.Getter;
import lombok.Setter;

@Entity
@Table(name = "employee_advance")
@Getter
@Setter
public class EmployeeAdvance extends BaseEntity {

    @NotNull
    @ManyToOne
    @JoinColumn(name = "employee_id")
    private Employee employee;

    @NotNull
    private LocalDate advanceDate;

    @NotNull
    @DecimalMin("0.01")
    private BigDecimal amount;

    private String purpose;

    @Enumerated(EnumType.STRING)
    private ApprovalStatus status = ApprovalStatus.PENDING;
}
