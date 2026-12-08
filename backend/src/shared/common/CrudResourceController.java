package shared.common;

import java.util.List;

import org.springframework.data.domain.Page;
import org.springframework.data.domain.Pageable;
import org.springframework.data.domain.Sort;
import org.springframework.transaction.support.TransactionSynchronizationManager;
import org.springframework.web.bind.annotation.DeleteMapping;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PathVariable;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.RequestBody;
import org.springframework.web.bind.annotation.RequestParam;

import jakarta.validation.Valid;

/**
 * List / get / create / delete for one entity.
 * Subclasses change behaviour by overriding the do* hooks, not the mapped methods.
 */
public abstract class CrudResourceController<T extends BaseEntity> {

    protected final SearchableRepository<T> repo;
    private final String[] searchFields;

    protected CrudResourceController(SearchableRepository<T> repo, String... searchFields) {
        this.repo = repo;
        this.searchFields = searchFields.clone();
    }

    @GetMapping
    public Object list(@RequestParam(required = false) Integer page,
                       @RequestParam(defaultValue = "20") int size,
                       @RequestParam(defaultValue = "") String q) {
        String term = ListSearch.term(q);
        if (page != null) {
            Pageable paging = PageResponse.pageable(page, size, defaultSort());
            return PageResponse.of(term.isEmpty() ? findPage(paging) : searchPage(term, paging));
        }
        return findAll();
    }

    @GetMapping("/{id}")
    public T get(@PathVariable Long id) {
        return load(id);
    }

    @PostMapping
    public T create(@Valid @RequestBody T body) {
        body.setId(null);
        T saved = doCreate(body);
        flushMutation();
        return saved;
    }

    @DeleteMapping("/{id}")
    public void delete(@PathVariable Long id) {
        doDelete(load(id));
        flushMutation();
    }

    protected final void flushMutation() {
        // Tenant RLS can keep a transaction open through response serialization.
        // Surface database constraints while MVC can still map the failure.
        if (TransactionSynchronizationManager.isActualTransactionActive()) {
            repo.flush();
        }
    }

    protected T load(Long id) {
        return repo.findById(id).orElseThrow(() -> ApiException.notFound("Record " + id + " not found"));
    }

    protected Sort defaultSort() {
        return Sort.by(Sort.Direction.DESC, "id");
    }

    protected Page<T> findPage(Pageable pageable) {
        return repo.findAll(pageable);
    }

    protected Page<T> searchPage(String term, Pageable pageable) {
        if (searchFields.length == 0) return findPage(pageable);
        return repo.findAll(ListSearch.matches(term, searchFields), pageable);
    }

    protected List<T> findAll() {
        return repo.findAll(defaultSort());
    }

    protected T doCreate(T entity) {
        return repo.save(entity);
    }

    protected void doDelete(T entity) {
        repo.delete(entity);
    }
}
