# No `double` in device kernels' LLVM IR (D-157; extends D-047): the hook-based half. Metal
# has no doubles, so device code never touches Float64 (CLAUDE.md); ROCm has them and would
# run such code silently. The check of every kernel the GPU group compiles is
# `test/shared/device_ir_scan.jl` (each kernel checked when it is built, the verdicts
# reported at the end of both GPU suites) with its coverage check
# `test/device_coverage.jl`; this file holds what needs GPUCompiler's compile hook:
#
# negative controls for the scan itself: a kernel that widens to Float64 through a Float64
# literal, and one that converts explicitly, are flagged; their Float32 twin is not.
#
# ROCm only (included first from test/gpu.jl when POTTS_GPU=rocm).

@testsetup module DeviceIrSetup
using PottsDynamics, Test
using PottsDynamics: CorePotts
isdefined(@__MODULE__, :PottsDevices) || include(joinpath(@__DIR__, "shared", "devices.jl"))
# module DeviceIR
include(joinpath(@__DIR__, "shared", "export_visible.jl"))
end

@testsetup module DeviceIR
using PottsDynamics, Test
using PottsDynamics: CorePotts
isdefined(@__MODULE__, :PottsDevices) || include(joinpath(@__DIR__, "shared", "devices.jl"))

using Test, PottsDynamics, PottsModels

using PottsDynamics: CorePotts

import AMDGPU

const GPUCompiler = AMDGPU.GPUCompiler

const KA = CorePotts.KernelAbstractions

# the LLVM type token `double`, not part of a name (`%double`, `@julia_double_1`, `.double`)
const DOUBLE = r"(?<![%@.\w\"])double(?![\w.\"])"

"""Run `g()` with GPUCompiler's compile hook set to `h`: a `Ref` up to GPUCompiler 1, a
`ScopedValue` from GPUCompiler 2 on."""
function with_compile_hook(g, h)
    if GPUCompiler.compile_hook isa Base.ScopedValues.ScopedValue
        return Base.ScopedValues.with(g, GPUCompiler.compile_hook => h)
    end
    old = GPUCompiler.compile_hook[]
    GPUCompiler.compile_hook[] = h
    try
        return g()
    finally
        GPUCompiler.compile_hook[] = old
    end
end

"""`[(kernel, optimized LLVM module)]` of every distinct kernel compiled while `f()` runs.
While a hook is set GPUCompiler recompiles at every launch, so `f` should be short."""
function kernels_ir(f)
    out = Tuple{String, String}[]
    seen = Set{Any}()
    function hook(job)
        key = (job.source, job.config)
        key in seen && return nothing
        push!(seen, key)
        # code_llvm compiles again: no hook inside it, so no re-entry
        ir = with_compile_hook(nothing) do
            sprint(io -> GPUCompiler.code_llvm(io, job; dump_module = true))
        end
        push!(out, (string(job.source.specTypes), ir))
        return nothing
    end
    with_compile_hook(hook) do
        f()
        AMDGPU.synchronize()
    end
    return out
end

"""The lines of `ir` that mention `double`."""
doubles(ir) = filter(l -> occursin(DOUBLE, l), split(ir, '\n'))

const RUNTIME_CALL =
    r"\bcall\b.*@(?:i?jl_(?:alloc\w*|gc_(?:pool|big)_alloc\w*|apply_generic|throw))\b"

"""The lines of `ir` calling runtime Julia allocation, dynamic dispatch, or throw."""
runtime_calls(ir) = filter(l -> occursin(RUNTIME_CALL, l), split(ir, '\n'))

# A throw exit on ROCm: a branch to the block of a checked conversion or bounds check
# (`exception`) or of a checked division (`fail`), a call of a `julia_*throw*` function,
# or the end of the wave that AMDGPU's exception report inlines (`llvm.amdgcn.endpgm`).
const THROW_EXIT = Regex(
    raw"\blabel %(?:exception|fail)[\w.]*|" *
        raw"\bcall\b.*@(?:julia_\w*throw\w*|llvm\.amdgcn\.endpgm)\b"
)

"""The lines of `ir` that are a throw exit (`THROW_EXIT`)."""
throw_exits(ir) = filter(l -> occursin(THROW_EXIT, l), split(ir, '\n'))

# --- negative controls ----------------------------------------------------------------
KA.@kernel function devir_f64_literal!(a)
    i = KA.@index(Global, Linear)
    @inbounds a[i] = a[i] * 1.000000001          # Float32 * Float64 literal → Float64
end

KA.@kernel function devir_f64_convert!(a)
    i = KA.@index(Global, Linear)
    @inbounds a[i] = Float32(sqrt(Float64(a[i])))
end

KA.@kernel function devir_f32!(a)
    i = KA.@index(Global, Linear)
    @inbounds a[i] = a[i] * 1.000000001f0
end

# a checked division (zero divisor), a checked conversion, and an unchecked division
KA.@kernel function devir_div!(a, b)
    i = KA.@index(Global, Linear)
    @inbounds a[i] = div(a[i], b[i])
end

KA.@kernel function devir_convert!(a, x)
    i = KA.@index(Global, Linear)
    @inbounds a[i] = Int32(x[i])
end

KA.@kernel function devir_udiv!(a, b)
    i = KA.@index(Global, Linear)
    @inbounds a[i] = CorePotts._udiv(a[i], b[i])
end

include(joinpath(@__DIR__, "shared", "export_visible.jl"))
end

@testitem "device IR: the scan flags a Float64-touching kernel (negative control)" setup = [
    DeviceIR,
] tags = [
    :potts, :device_ir, :gpu, :rocm, :device,
] begin
    @testset "device IR: the scan flags a Float64-touching kernel (negative control)" begin
        backend = AMDGPU.ROCBackend()
        for (k, flagged) in (
                (devir_f64_literal!, true), (devir_f64_convert!, true), (
                    devir_f32!, false,
                ),
            )
            a = AMDGPU.ROCArray(ones(Float32, 8))
            irs = kernels_ir(() -> k(backend)(a; ndrange = 8))
            # the hook saw the kernel
            @test length(irs) == 1
            @test any(!isempty ∘ doubles ∘ last, irs) == flagged
            @test !any(!isempty ∘ runtime_calls ∘ last, irs)
            # and it ran
            @test Array(a)[1] ≈ (k === devir_f64_convert! ? 1.0f0 : 1.000000001f0)
        end
    end
end

@testitem "device IR: runtime call scanner catches alloc, dispatch, throw" setup = [
    DeviceIR,
] tags = [
    :potts, :device_ir, :gpu, :rocm, :device,
] begin
    @testset "device IR: runtime call scanner catches alloc, dispatch, throw" begin
        bad_alloc = "  %1 = call ptr @ijl_alloc_array_1d(ptr null, i64 4)"
        bad_gc = "  %2 = call ptr @jl_gc_pool_alloc(ptr null, i32 8, i32 16)"
        bad_disp = "  %3 = call ptr @ijl_apply_generic(ptr null, ptr null, i32 1)"
        bad_throw = "  call void @ijl_throw(ptr null)"
        ok_sym = "@_Z16gpu_test_jl_sym_convert = external global ptr"
        ok_trap = "  unreachable"
        for line in (bad_alloc, bad_gc, bad_disp, bad_throw)
            @test length(runtime_calls(line)) == 1
        end
        @test isempty(runtime_calls(ok_sym * "\n" * ok_trap))
    end
end

@testitem "device IR: the throw-exit scan flags a checked division" setup = [
    DeviceIR,
] tags = [
    :potts, :device_ir, :gpu, :rocm, :device,
] begin
    # negative control of the next item: the scan must see a throw exit when there is one
    backend = AMDGPU.ROCBackend()
    for (k, x, flagged) in (
            (devir_div!, Int32[2, 3], true),
            (devir_convert!, [1, 2], true),
            (devir_udiv!, UInt32[2, 3], false),
        )
        a = AMDGPU.ROCArray(eltype(x) == UInt32 ? UInt32[4, 6] : Int32[4, 6])
        irs = kernels_ir(() -> k(backend)(a, AMDGPU.ROCArray(x); ndrange = 2))
        @test length(irs) == 1
        @test !isempty(throw_exits(last(only(irs)))) == flagged
        @test Array(a) == (k === devir_convert! ? [1, 2] : [2, 2])
    end
    # an exit label with a suffix, as LLVM names a block it copies
    @test length(throw_exits("  br i1 %c, label %exception12, label %L5")) == 1
    @test isempty(throw_exits("gpu_exception_site.exit:  ; No predecessors!"))
end

# CLAUDE.md: no `throw` inside kernels (a kernel sets a status word). A checked conversion,
# a checked division or a bounds check in device code is a throw exit (`THROW_EXIT`); it
# keeps the exception arguments live in every work item, and on ROCm the sweep kernel
# spilled registers for them (the kernel shrink, PR #320). The sweep kernel of these
# models has none, the Zajac term included (its neighbor owners are read by selects over
# constant indices, not by a checked `fr.nb[k]`) and compartments (the cluster reads and
# the contact loop without branches), in its per-phase form and fused into one launch per
# MCS (`fused_mcs_kernel!`, the re-centering inlined), and neither has pass 1 of the
# lifecycle walk of the growing monolayer, the reference monolayer (reverse pairs) and
# Fortuna (third-cell lists and moment pairs, 3D). The fold of the walk (its moments
# re-centered) and the re-centering between sweeps of the reference monolayer, Fortuna and
# the Zajac term (its contact pair rows compacted by an unchecked division) have none, and
# neither have Fortuna's join and pass 2 of its conversion walk (`_cv_*` hooks: the flags
# and the write lists by atomics).
@testitem "device IR: the sweep and the lifecycle walk have no throw exit" setup = [
    DeviceIR,
] tags = [
    :potts, :device_ir, :gpu, :rocm, :device,
] begin
    using PottsDynamics, PottsModels
    # contact pairs, moments and their anchors (the Zajac term of
    # gpu_interfaces_tests.jl on a smaller tiling); on a closed lattice the store derives
    # a partner's slot instead of a scan of its row (`ContactPairs{R, true}`)
    @potts_model DevIrZajac begin
        @structural_parameters begin
            boundary = Periodic()
        end
        @kinds medium cell
        @parameters begin
            λ = 2.0
            V₀ = 18.0
            J[kind, kind] = [0 8; 8 4]
            α = 1.5
        end
        @lattice Lattice((24, 24); boundary, neighborhood = Moore(1))
        @energy begin
            cells(cell) => λ * (volume - V₀)^2
            contacts => J[kind, neighbor_kind]
            interfaces(cell, cell) => -common_surface_area *
                (α * eccentricity[a] * axis_distance(a, interface_centroid)) *
                (α * eccentricity[b] * axis_distance(b, interface_centroid))
        end
        @sweep Metropolis(; temperature = 6.0)
    end
    zσ = zeros(Int32, 24, 24)
    for i in 0:2, j in 0:2
        zσ[3 + 6i .+ (1:5), 3 + 6j .+ (1:5)] .= 3i + j + 1
    end
    # compartments: the medium reads of `cluster`, `kind` and the cell columns without a
    # branch on the cell id, and the contact loop and the cluster surface change without
    # a branch on the neighbor (the compartments gate case on a smaller lattice)
    @potts_model DevIrCompartments begin
        @kinds medium cytoplasm nucleus
        @parameters begin
            J[kind, kind] = [0 16 16; 16 14 30; 16 30 14]
            Jint = 2.0
            V₀[kind] = [0.0, 48.0, 16.0]
            Vc = 64.0
            Sc = 32.0
        end
        @lattice Lattice((32, 32); neighborhood = Moore(1))
        @energy begin
            cells => (volume - V₀[kind])^2
            contacts => ifelse(
                cluster[owner] == cluster[neighbor_owner], Jint, J[kind, neighbor_kind]
            )
            clusters(cytoplasm) =>
                (cluster_volume - Vc)^2 + 0.1 * (cluster_surface - Sc)^2
        end
        @constraint no_extinction
        @sweep Metropolis(; temperature = 10.0)
    end
    cσ = zeros(Int32, 32, 32)
    for i in 0:2, j in 0:2
        c = 3i + j + 1
        cσ[2 + 10i .+ (1:8), 2 + 10j .+ (1:8)] .= c
        cσ[4 + 10i .+ (1:4), 4 + 10j .+ (1:4)] .= c + 9
    end
    gg = graner_glazier_state()
    wσ = zeros(Int32, 40, 40)
    wσ[15:25, 15:25] .= 1
    # 3D, a cluster of two cells: pass 1 lists third cells and folds moment pairs
    fs = FortunaMigration(; name = :f, lattice = fortuna_dims(6, 0.05))
    problems = [
        "GranerGlazier" => PottsProblem(
            GranerGlazier(; name = :gg), [ownership => gg[1], kind => gg[2]], (0, 10);
            T = Float32
        ),
        "WortelAct" => PottsProblem(
            WortelAct(; name = :w, lattice = (40, 40)), [ownership => wσ, kind => [:cell]],
            (0, 10); T = Float32
        ),
        "Zajac term" => PottsProblem(
            DevIrZajac(; name = :z), [ownership => zσ, kind => fill(:cell, 9)], (0, 10);
            T = Float32
        ),
        "Zajac term, closed" => PottsProblem(
            DevIrZajac(; name = :zc, boundary = Closed()),
            [ownership => zσ, kind => fill(:cell, 9)], (0, 10); T = Float32
        ),
        "Compartments" => PottsProblem(
            DevIrCompartments(; name = :c), [
                ownership => cσ, kind => [fill(:cytoplasm, 9); fill(:nucleus, 9)],
                cluster => [1:9; 1:9],
            ], (0, 10); T = Float32
        ),
        "OpenVTReferenceMonolayer" => PottsProblem(
            OpenVTReferenceMonolayer(; name = :r, lattice = (48, 48)),
            openvt_reference_state(; lattice = (48, 48)), (0, 10); T = Float32,
            capacity = 128
        ),
        "OpenVTGrowingMonolayer" => PottsProblem(
            OpenVTGrowingMonolayer(; name = :o, lattice = (48, 48)),
            openvt_monolayer_state(; lattice = (48, 48)), (0, 10); T = Float32,
            capacity = 64
        ),
        "Fortuna" => PottsProblem(
            fs, [fortuna_state(6, fs); :R => 6.0; :φ_l => 0.05], (0, 10); T = Float32,
            field_solver = ExplicitEuler(substeps = 1)
        ),
    ]
    # the closed Zajac problem's store derives the partner's slot; the periodic one scans
    zs = Dict(problems)
    @test PottsDynamics.CorePotts._closed_pairs(
        zs["Zajac term, closed"].relations.contact_pairs
    )
    @test !PottsDynamics.CorePotts._closed_pairs(zs["Zajac term"].relations.contact_pairs)
    backend = PottsDevices.device_backend()
    CP = PottsDynamics.CorePotts
    for (name, prob) in problems
        @testset "$name" begin
            # an MCS is one launch (`fused_mcs_kernel!`) when the model has no serial pass
            # and its blocks fit in one workgroup of the compiled fused kernel; the
            # per-phase launches of a larger lattice are forced on a second run
            fusable = Ref(false)
            ir = kernels_ir() do
                for fused in (true, false)
                    integ = init(prob, CheckerboardCPM(); backend, save_everystep = false)
                    c = integ.cache
                    nb = CP.nblocks(c.layout)
                    lim = min(
                        CP.KernelInterface.max_work_group_size(backend), CP.FUSED_GROUP_MAX
                    )
                    fusable[] = !CP._serial_pass(c.serial, c.args.f) && nb <= lim &&
                        nb <= CP._max_group(
                        backend, c.fused, lim,
                        CP._with_round(
                            c.args, CP._fused_round(c, integ.p, 0, 1, length(c.order))
                        )
                    )
                    @test (c.group > 0) == fusable[]
                    @test c.group == 0 || nb <= c.group <= lim
                    fused || CP._fuse_mcs!(c, 0)
                    step!(integ)
                    step!(integ)
                end
            end
            kernels = fusable[] ? ("gpu_block_kernel!", "gpu_fused_mcs_kernel!") :
                ("gpu_block_kernel!",)
            for kname in kernels
                sweep = filter(k -> occursin(kname, first(k)), ir)
                @test !isempty(sweep)
                for (sig, m) in sweep
                    @test isempty(throw_exits(m))
                end
            end
            if name in ("OpenVTGrowingMonolayer", "OpenVTReferenceMonolayer", "Fortuna")
                pass1 = filter(k -> occursin("gpu__walk_pass1!", first(k)), ir)
                @test !isempty(pass1)
                for (sig, m) in pass1
                    @test isempty(throw_exits(m))
                end
            end
            if name in ("OpenVTReferenceMonolayer", "Fortuna")
                fold = filter(k -> occursin("gpu__walk_fold!", first(k)), ir)
                @test !isempty(fold)
                for (sig, m) in fold
                    @test isempty(throw_exits(m))
                end
            end
            recentered = (
                "OpenVTReferenceMonolayer", "Fortuna", "Zajac term", "Zajac term, closed",
            )
            if name in recentered
                # the moments re-centered and the contact pair rows compacted between
                # sweeps (`_recenter!`, `_compact_pairs!`)
                rc = filter(k -> occursin("gpu_recenter_kernel!", first(k)), ir)
                @test !isempty(rc)
                for (sig, m) in rc
                    @test isempty(throw_exits(m))
                end
            end
            if name == "Fortuna"
                # the join of the add targets (it re-centers them)
                joins = filter(k -> occursin("gpu__walk_join!", first(k)), ir)
                @test !isempty(joins)
                for (sig, m) in joins
                    @test isempty(throw_exits(m))
                end
                pass2 = filter(ir) do k
                    occursin("gpu__walk_pass2!", first(k)) && occursin("_cv_", first(k))
                end
                @test !isempty(pass2)
                for (sig, m) in pass2
                    @test isempty(throw_exits(m))
                end
            end
        end
    end
end

# The batched specializations of the same kernels (`EnsembleBatched`, D-408): the fused MCS
# with the arena slice (`_ArenaSlice`: replica r's arrays rebuilt at an offset, its key and,
# in a temperature sweep, its parameters read from device vectors) and the batched phase
# bodies (WortelAct's Act `SitePhase` through `_replica_body!`; the history pushes and
# copies of a model with lags through `_replica_arrays_body!`) have no throw exit, as the
# solo kernels (`_NoSlice`) above.
@testitem "device IR: the batched sweep and phases have no throw exit" setup = [
    DeviceIR,
] tags = [
    :potts, :device_ir, :gpu, :rocm, :device,
] begin
    using PottsDynamics, PottsModels
    # a site lag (a history push) and a cell lag (a push with birth stamps and their copy)
    @potts_model BatchLags begin
        @kinds medium A
        @variables begin
            w(site) = 0.0
            wlag(site) = 0.0
            u(cell) = 0.0
            ulag(cell) = 0.0
        end
        @lattice Lattice((40, 40))
        @after_mcs begin
            w ~ Pre(w) + 1
            wlag ~ lag(w, 2)
            u ~ Pre(u) + 0.5
            ulag ~ lag(u, 2)
        end
        @sweep Metropolis(; temperature = 1.0)
    end
    CP = PottsDynamics.CorePotts
    backend = PottsDevices.device_backend()
    gg = graner_glazier_state()
    wσ = zeros(Int32, 40, 40)
    wσ[15:25, 15:25] .= 1
    gprob = PottsProblem(
        GranerGlazier(; name = :gb), [ownership => gg[1], kind => gg[2]], (0, 10);
        T = Float32
    )
    wprob = PottsProblem(
        WortelAct(; name = :wb, lattice = (40, 40)), [ownership => wσ, kind => [:cell]],
        (0, 10); T = Float32
    )
    rep(prob, r) = remake(prob; replica = prob.replica + UInt32(r))
    for (name, probs) in (
            "GranerGlazier" => [rep(gprob, r) for r in 1:3],
            "WortelAct" => [rep(wprob, r) for r in 1:3],
        )
        @testset "$name" begin
            ir = kernels_ir() do
                B = CP._batch_build(
                    probs, CheckerboardCPM(); backend, save_everystep = false
                )
                CP._bstep!(B)
                CP._bstep!(B)
            end
            fused = filter(k -> occursin("gpu_fused_mcs_kernel!", first(k)), ir)
            batched = filter(k -> occursin("_ArenaSlice", first(k)), fused)
            @test !isempty(batched)
            for (sig, m) in batched
                @test isempty(throw_exits(m))
            end
            if name == "WortelAct"
                bodies = filter(k -> occursin("_replica_body!", first(k)), ir)
                @test !isempty(bodies)
                for (sig, m) in bodies
                    @test isempty(throw_exits(m))
                end
            end
        end
    end
    @testset "per-replica parameters" begin
        # a temperature sweep: the parameters differ, so each replica reads its own
        probs = [remake(rep(gprob, r); p = [:T => 5.0 * r]) for r in 1:3]
        ir = kernels_ir() do
            B = CP._batch_build(probs, CheckerboardCPM(); backend, save_everystep = false)
            @test B.ps !== nothing
            CP._bstep!(B)
        end
        batched = filter(
            k -> occursin("gpu_fused_mcs_kernel!", first(k)) &&
                occursin("_ArenaSlice", first(k)),
            ir
        )
        @test !isempty(batched)
        for (sig, m) in batched
            @test isempty(throw_exits(m))
        end
    end
    @testset "history pushes and copies" begin
        lprob = PottsProblem(
            BatchLags(; name = :lb), [ownership => wσ, kind => [1]], (0, 10); T = Float32
        )
        probs = [rep(lprob, r) for r in 1:3]
        ir = kernels_ir() do
            B = CP._batch_build(probs, CheckerboardCPM(); backend, save_everystep = false)
            @test B.phases
            CP._bstep!(B)
            CP._bstep!(B)
        end
        bodies = filter(k -> occursin("_replica_arrays_body!", first(k)), ir)
        # the site push, the cell push with births, and the stamps' copy
        @test length(bodies) >= 3
        for (sig, m) in bodies
            @test isempty(throw_exits(m))
        end
    end
end
