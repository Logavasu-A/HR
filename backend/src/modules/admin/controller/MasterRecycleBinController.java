package modules.admin.controller;

import lombok.RequiredArgsConstructor;
import modules.admin.service.MasterRecycleBin;
import modules.admin.service.MasterRecycleBin.Entry;
import modules.admin.service.MasterRecycleBin.Kind;
import org.springframework.web.bind.annotation.*;
import shared.common.PageResponse;

@RestController
@RequestMapping("/api/recycle-bin")
@RequiredArgsConstructor
public class MasterRecycleBinController {
    private final MasterRecycleBin bin;

    @GetMapping
    public PageResponse<Entry> list(@RequestParam(required = false) Kind kind,
                                  @RequestParam(defaultValue = "0") int page,
                                  @RequestParam(defaultValue = "20") int size) {
        return bin.list(kind, page, size);
    }

    @PostMapping("/{kind}/{id}/restore")
    public void restore(@PathVariable Kind kind, @PathVariable long id) {
        bin.restore(kind, id);
    }
}
