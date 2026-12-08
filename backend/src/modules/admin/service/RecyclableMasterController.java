package modules.admin.service;

import shared.common.BaseEntity;
import shared.common.CrudController;
import shared.common.SearchableRepository;

public abstract class RecyclableMasterController<T extends BaseEntity> extends CrudController<T> {
    private final MasterRecycleBin bin;
    private final MasterRecycleBin.Kind kind;

    protected RecyclableMasterController(SearchableRepository<T> repo, MasterRecycleBin bin, MasterRecycleBin.Kind kind,
                                         String... searchFields) {
        super(repo, searchFields);
        this.bin = bin;
        this.kind = kind;
    }

    @Override
    protected void doDelete(T entity) {
        bin.recycle(kind, entity.getId());
    }
}
