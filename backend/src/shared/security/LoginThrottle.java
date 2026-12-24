package shared.security;

import java.time.Duration;
import java.time.Instant;
import java.util.Map;
import java.util.concurrent.ConcurrentHashMap;

import org.springframework.stereotype.Component;

/**
 * Locks a company sign-in for a few minutes after repeated wrong passwords.
 * Counts are held in memory: they reset on restart and are not shared between server instances.
 */
@Component
public class LoginThrottle {

    private static final int MAX_ATTEMPTS = 5;
    private static final Duration LOCK = Duration.ofMinutes(5);
    private static final Duration FORGET = Duration.ofMinutes(15);
    private static final int MAX_TRACKED = 10_000;

    private record Attempts(int count, Instant last, Instant lockedUntil) {
        boolean locked(Instant now) {
            return lockedUntil != null && lockedUntil.isAfter(now);
        }

        boolean stale(Instant now) {
            return !locked(now) && (lockedUntil != null || last.plus(FORGET).isBefore(now));
        }
    }

    private final Map<String, Attempts> attempts = new ConcurrentHashMap<>();

    /** Counts an attempt before the password is checked, so parallel guesses cannot slip past the limit. */
    public boolean tryAttempt(String key) {
        return tryAttempt(key, Instant.now());
    }

    boolean tryAttempt(String key, Instant now) {
        if (attempts.size() >= MAX_TRACKED) prune(now);
        boolean[] allowed = {true};
        attempts.compute(key, (k, old) -> {
            if (old != null && old.locked(now)) {
                allowed[0] = false;
                return old;
            }
            int count = old == null || old.stale(now) ? 1 : old.count() + 1;
            return new Attempts(count, now, count >= MAX_ATTEMPTS ? now.plus(LOCK) : null);
        });
        return allowed[0];
    }

    /** A correct password, or an administrator reset, starts the count again. */
    public void clear(String key) {
        attempts.remove(key);
    }

    private void prune(Instant now) {
        attempts.values().removeIf(entry -> entry.stale(now));
        if (attempts.size() >= MAX_TRACKED) attempts.values().removeIf(entry -> !entry.locked(now));
    }

    public static String accountKey(Object tenantId, long userId) {
        return "account:" + tenantId + ":" + userId;
    }
}
