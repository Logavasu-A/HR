package modules.admin.controller;

import io.swagger.v3.oas.annotations.Operation;
import io.swagger.v3.oas.annotations.tags.Tag;
import lombok.RequiredArgsConstructor;
import modules.admin.service.MasterRecycleBin;
import modules.admin.service.MasterRecycleBin.Entry;
import modules.admin.service.MasterRecycleBin.Kind;
import org.springframework.web.bind.annotation.*;
import shared.common.PageResponse;

@Tag(name = "Admin · Recycle Bin", description = "Restore deleted master records, employees and users.")
@RestController
@RequestMapping("/api/recycle-bin")
@RequiredArgsConstructor
public class MasterRecycleBinController {
    private final MasterRecycleBin bin;

    @Operation(summary = "List deleted records")
    @GetMapping
    public PageResponse<Entry> list(@RequestParam(required = false) Kind kind,
                                  @RequestParam(defaultValue = "0") int page,
                                  @RequestParam(defaultValue = "20") int size) {
        return bin.list(kind, page, size);
    }

    @Operation(summary = "Restore a deleted record")
    @PostMapping("/{kind}/{id}/restore")
    public void restore(@PathVariable Kind kind, @PathVariable long id) {
        bin.restore(kind, id);
    }
}
