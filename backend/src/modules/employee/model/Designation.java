package modules.employee.model;

import shared.common.BaseEntity;

import jakarta.persistence.Entity;
import jakarta.persistence.Table;
import jakarta.validation.constraints.NotBlank;
import lombok.Getter;
import lombok.Setter;

import org.hibernate.annotations.SQLRestriction;

@Entity
@SQLRestriction("deleted_at is null")
@Table(name = "designation")
@Getter
@Setter
public class Designation extends BaseEntity {

    @NotBlank
    private String name;

    private String description;
}
