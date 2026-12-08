package modules.leave.model;

import java.math.BigDecimal;

import shared.common.BaseEntity;

import jakarta.persistence.Entity;
import jakarta.persistence.Table;
import jakarta.validation.constraints.NotBlank;
import jakarta.validation.constraints.PositiveOrZero;
import lombok.Getter;
import lombok.Setter;

import org.hibernate.annotations.SQLRestriction;

@Entity
@SQLRestriction("deleted_at is null")
@Table(name = "leave_type")
@Getter
@Setter
public class LeaveType extends BaseEntity {

    @NotBlank
    private String name;

    @PositiveOrZero
    private BigDecimal maxDaysPerYear;

    private boolean carryForward;

    /** Leave without pay: reduces salary and needs no allocation. */
    private boolean unpaid;

    /** Allows applying even when the balance is not enough. */
    private boolean allowNegative;
}
