package shared.openapi;

import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.boot.autoconfigure.condition.ConditionalOnProperty;
import org.springframework.boot.web.context.WebServerInitializedEvent;
import org.springframework.context.event.EventListener;
import org.springframework.stereotype.Component;

/** Prints the API documentation address in the console when the backend starts. */
@Component
@ConditionalOnProperty(name = "app.docs.enabled", havingValue = "true")
public class ApiDocsStartupLink {
    private static final Logger log = LoggerFactory.getLogger(ApiDocsStartupLink.class);

    @EventListener
    public void print(WebServerInitializedEvent event) {
        log.info("API docs (Swagger): http://localhost:{}/docs", event.getWebServer().getPort());
    }
}
