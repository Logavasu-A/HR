package shared.common;

import java.util.Arrays;
import java.util.HashMap;
import java.util.Map;

import jakarta.persistence.criteria.CriteriaBuilder;
import jakarta.persistence.criteria.Expression;
import jakarta.persistence.criteria.From;
import jakarta.persistence.criteria.JoinType;
import jakarta.persistence.criteria.Path;
import jakarta.persistence.criteria.Predicate;
import org.hibernate.query.criteria.JpaExpression;
import org.springframework.data.jpa.domain.Specification;

public final class ListSearch {
    private ListSearch() {}

    public static String term(String query) {
        String term = query.strip();
        if (term.length() > 120) throw ApiException.badRequest("Use at most 120 characters to search.");
        return term;
    }

    /** Field paths are supplied by controllers and only include values displayed by the list. */
    public static <T> Specification<T> matches(String term, String... fields) {
        return (root, query, cb) -> {
            Map<String, From<?, ?>> joins = new HashMap<>();
            Expression<String> needle = cb.lower(cb.literal(term));
            Predicate[] matches = Arrays.stream(fields)
                    .map(field -> searchableText(root, field, cb, joins))
                    .map(value -> cb.greaterThan(cb.locate(cb.lower(value), needle), 0))
                    .toArray(Predicate[]::new);
            return cb.or(matches);
        };
    }

    public static <T> Specification<T> forEmployee(long employeeId) {
        return (root, query, cb) -> cb.equal(root.get("employee").get("id"), employeeId);
    }

    private static Expression<String> searchableText(From<?, ?> root, String field, CriteriaBuilder cb,
                                                      Map<String, From<?, ?>> joins) {
        String[] path = field.split("\\.", 2);
        From<?, ?> source = root;
        String attribute = path[0];
        if (path.length == 2) {
            if (path[1].equals("length")) return ((JpaExpression<?>) cb.size(root.<java.util.Collection<?>>get(attribute))).cast(String.class);
            source = joins.computeIfAbsent(attribute, name -> root.join(name, JoinType.LEFT));
            attribute = path[1];
        }
        if ("fullName".equals(attribute)) {
            return cb.trim(cb.concat(cb.concat(cb.coalesce(source.<String>get("firstName"), ""), " "),
                    cb.coalesce(source.<String>get("lastName"), "")));
        }
        Path<?> value = source.get(attribute);
        if (value.getJavaType() == Boolean.class || value.getJavaType() == boolean.class) {
            return cb.<String>selectCase().when(cb.isTrue(source.get(attribute)), "Yes")
                    .when(cb.isFalse(source.get(attribute)), "No").otherwise("");
        }
        if (value.getJavaType() == String.class) return source.get(attribute);
        Expression<String> text = ((JpaExpression<?>) value).cast(String.class);
        if (value.getJavaType().isEnum()) {
            return cb.function("replace", String.class, text, cb.literal("_"), cb.literal(" "));
        }
        return text;
    }
}
