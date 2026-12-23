# A standalone `SiteWalk` cannot be deep-copied safely on the CPU (draft, not opened)

Found while adding the deepcopy fixes of KA 0.10 PR 1 (feat/ka010-port).

On KA 0.10's CPU backend, a launch argument converts to a raw pointer (`CLDeviceArray`). PR 1 gives the checkerboard cache, the lifecycle pipeline and the convert pipeline a `deepcopy_internal` that resets the copy's launch task, so the copy converts its arguments again. `AllocationScan` converts again at copy time.

`SiteWalk` has no such method. It does not keep its bound objects in host form, so it cannot convert them again by itself. Today this is safe: every `SiteWalk` is owned by a pipeline, and the pipeline converts it again when its own task reset fires. A `SiteWalk` that is deep-copied on its own and then launched would write into the original's arrays.

Options:
(a) Keep the host-form arguments in `SiteWalk` (the cost is one more field) and add a `deepcopy_internal`.
(b) Make `deepcopy_internal(::SiteWalk, ::IdDict)` throw. It is internal, so nothing outside a pipeline copies it.
(c) Document the owner rule in the `SiteWalk` docstring.
