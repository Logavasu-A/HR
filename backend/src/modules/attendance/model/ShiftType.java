package modules.attendance.model;

import java.time.LocalTime;

import shared.common.BaseEntity;

import jakarta.persistence.Entity;
import jakarta.persistence.Table;
import jakarta.validation.constraints.NotBlank;
import jakarta.validation.constraints.Min;
import lombok.Getter;
import lombok.Setter;

import org.hibernate.annotations.SQLRestriction;

@Entity
@SQLRestriction("deleted_at is null")
@Table(name = "shift_type")
@Getter
@Setter
public class ShiftType extends BaseEntity {

    @NotBlank
    private String name;

    private LocalTime startTime;

    private LocalTime endTime;

    @Min(0)
    private Integer graceMinutes;
}
