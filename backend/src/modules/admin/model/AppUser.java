package modules.admin.model;

import java.time.OffsetDateTime;

import com.fasterxml.jackson.annotation.JsonIgnore;
import com.fasterxml.jackson.annotation.JsonProperty;
import shared.common.BaseEntity;
import modules.employee.model.Employee;

import jakarta.persistence.Column;
import jakarta.persistence.Entity;
import jakarta.persistence.JoinColumn;
import jakarta.persistence.ManyToOne;
import jakarta.persistence.Table;
import jakarta.persistence.Transient;
import jakarta.validation.constraints.NotBlank;
import jakarta.validation.constraints.NotNull;
import jakarta.validation.constraints.Email;
import jakarta.validation.constraints.Size;
import lombok.Getter;
import lombok.Setter;

@Entity
@Table(name = "company_user")
@Getter
@Setter
public class AppUser extends BaseEntity {

    @NotBlank
    @Size(max = 80)
    private String username;

    @Email
    @Size(max = 160)
    private String email;

    @JsonIgnore
    private String passwordHash;

    /** Plain password, accepted on create / update only and never stored or returned. */
    @Transient
    @JsonProperty(access = JsonProperty.Access.WRITE_ONLY)
    private String password;

    @NotNull
    @ManyToOne
    @JoinColumn(name = "role_id")
    private Role role;

    @ManyToOne
    @JoinColumn(name = "employee_id")
    private Employee employee;

    private boolean active = true;

    /** Set only by the Recycle Bin; a normal save never changes these. */
    @JsonIgnore
    @Column(insertable = false, updatable = false)
    private OffsetDateTime deletedAt;

    @JsonIgnore
    @Column(insertable = false, updatable = false)
    private String deletedBy;
}
