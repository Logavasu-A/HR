package shared.openapi;

import java.util.List;

import io.swagger.v3.oas.models.Components;
import io.swagger.v3.oas.models.OpenAPI;
import io.swagger.v3.oas.models.info.Info;
import io.swagger.v3.oas.models.security.SecurityScheme;
import io.swagger.v3.oas.models.servers.Server;
import org.springdoc.core.models.GroupedOpenApi;
import org.springframework.boot.autoconfigure.condition.ConditionalOnProperty;
import org.springframework.context.annotation.Bean;
import org.springframework.context.annotation.Configuration;
import org.springframework.web.servlet.config.annotation.ResourceHandlerRegistry;
import org.springframework.web.servlet.config.annotation.ViewControllerRegistry;
import org.springframework.web.servlet.config.annotation.WebMvcConfigurer;

/**
 * API documentation at /docs, present only when app.docs.enabled is true.
 * Everything it serves is outside /api, so the API security rules are unchanged.
 */
@Configuration
@ConditionalOnProperty(name = "app.docs.enabled", havingValue = "true")
public class ApiDocsConfig implements WebMvcConfigurer {

    static final String COMPANY_TOKEN = "companyToken";
    static final String PLATFORM_TOKEN = "platformToken";
    static final String WORKSPACE = "adminViewWorkspace";

    @Bean
    OpenAPI hrmsOpenApi() {
        return new OpenAPI()
                .info(new Info()
                        .title("HRMS API")
                        .version("0.1.0")
                        .description("""
                                Multi-company Human Resource Management System.

                                **Getting started**
                                1. Company APIs: call `POST /api/auth/login` (group *Authentication*), copy `token`, \
                                press **Authorize** and paste it into **companyToken**.
                                2. Platform APIs: call `POST /api/platform/auth/login` and paste that token into **platformToken**.
                                3. Admin View (a platform owner working inside one company): open a workspace with \
                                `PUT /api/platform/workspace`, then paste its `id` into **adminViewWorkspace** \
                                next to the platformToken. Clear it to call company APIs as a company user again.

                                **Conventions**
                                - List endpoints return a plain array, or a page object when `page` is sent (`size` 1 to 200).
                                - Errors are JSON: `{"message": "..."}`, sometimes with a `code`.
                                - A sign-in without a token is `401`; a missing permission is `403`.
                                - With financial controls on, payroll and banking calls need a password step-up \
                                (`POST /api/sensitive/step-up`), and changes need `X-HRMS-Confirm` and `X-HRMS-Reason`.
                                """))
                .servers(List.of(new Server().url("/").description("This server")))
                .components(new Components()
                        .addSecuritySchemes(COMPANY_TOKEN, bearer("Company user token from POST /api/auth/login."))
                        .addSecuritySchemes(PLATFORM_TOKEN, bearer("Platform owner token from POST /api/platform/auth/login."))
                        .addSecuritySchemes(WORKSPACE, new SecurityScheme()
                                .type(SecurityScheme.Type.APIKEY)
                                .in(SecurityScheme.In.HEADER)
                                .name("X-HRMS-Workspace")
                                .description("Admin View workspace id from PUT /api/platform/workspace. "
                                        + "Used together with platformToken.")));
    }

    private static SecurityScheme bearer(String description) {
        return new SecurityScheme().type(SecurityScheme.Type.HTTP).scheme("bearer").bearerFormat("JWT")
                .description(description);
    }

    @Bean
    GroupedOpenApi companyApi() {
        return group("company", "Company HR", "/api/core/**", "/api/attendance/**", "/api/leave/**",
                "/api/expense/**", "/api/payroll/**", "/api/recruitment/**", "/api/performance/**",
                "/api/dashboard/**", "/api/{module}/print-preview");
    }

    @Bean
    GroupedOpenApi administrationApi() {
        return group("administration", "Administration", "/api/admin/**", "/api/recycle-bin/**", "/api/sensitive/**");
    }

    @Bean
    GroupedOpenApi selfServiceApi() {
        return group("self-service", "Self-service", "/api/me/**", "/api/notifications/**");
    }

    @Bean
    GroupedOpenApi authenticationApi() {
        return group("auth", "Authentication", "/api/auth/**");
    }

    @Bean
    GroupedOpenApi platformApi() {
        return group("platform", "Platform", "/api/platform/**");
    }

    private static GroupedOpenApi group(String id, String name, String... paths) {
        return GroupedOpenApi.builder().group(id).displayName(name).pathsToMatch(paths).build();
    }

    @Override
    public void addResourceHandlers(ResourceHandlerRegistry registry) {
        registry.addResourceHandler("/docs/**").addResourceLocations("classpath:/api-docs/");
    }

    @Override
    public void addViewControllers(ViewControllerRegistry registry) {
        registry.addRedirectViewController("/docs", "/docs/index.html");
        registry.addViewController("/docs/").setViewName("forward:/docs/index.html");
    }
}
