# Lockless `@on_copy` cell writes on CheckerboardCPM (D-391 and its amendment of
# 2026-12-10). A cell column adds its changes atomically when one of its self-reading
# writes is a sum: the self-read once, as a bare term (`+=`, `-=`, `n[new] ± e`). Then
# every self-reading write of the column adds, each from one load of the cell (#229).
# In a column with no sum, every self-reading write is a plain store (#236).

@testsetup module OnCopyLocklessSetup
using PottsDynamics, Test
isdefined(@__MODULE__, :PottsDevices) || include(joinpath(@__DIR__, "shared", "devices.jl"))

# The cell writes of the generated commit of `sys`. `adds`: for each call
# `CorePotts.oncopy_cell!(st.cell.x, j, v, pre, ctx)`, the column `x` and the code
# assigned to `j`, `v` and `pre`. `stores`: the columns written by a plain store
# `st.cell.x[j] = …`
function ocl_paths(sys)
    code = PottsDynamics.generated_code(sys).commit!
    assigned = Dict{Symbol, Any}()
    calls = NTuple{4, Symbol}[]
    stores = Set{Symbol}()
    column(c) = c isa Expr && c.head === :. && c.args[1] == :(st.cell) ? c.args[2].value :
        nothing
    function visit(x)
        x isa Expr || return
        if x.head === :(=) && x.args[1] isa Symbol
            assigned[x.args[1]] = x.args[2]
        elseif x.head === :(=) && x.args[1] isa Expr && x.args[1].head === :ref &&
                (n = column(x.args[1].args[1])) !== nothing
            push!(stores, n)
        elseif x.head === :call && x.args[1] == :(CorePotts.oncopy_cell!)
            push!(calls, (column(x.args[2]), x.args[3], x.args[4], x.args[5]))
        end
        foreach(visit, x.args)
        return
    end
    visit(code)
    adds = [
        (; col, j = assigned[j], v = assigned[v], pre = assigned[pre], pre_name = pre)
            for (col, j, v, pre) in calls
    ]
    return (; adds, stores)
end

# whether code `ex` contains `y` (an `Expr` compared by value, or a `Symbol`)
ocl_contains(ex, y) = ex == y || (ex isa Expr && any(a -> ocl_contains(a, y), ex.args))

# Copies into one cell in one phase on a periodic 256² lattice with no medium, so each copy
# moves one site from `old` to `new`. If every copy's change counts exactly once, in every
# state `gain + loss` (`+=` and `-=`) and `net` (`n + 1` and `n - 1`) are each cell's
# volume change. `r` (`*= 2` into `new`, `/= 2` out of `old`) is a plain store, so it holds
# a value that a copy wrote: a power of two, as `r0 = 1`. An additive `r` would leave
# values that no copy wrote: two concurrent copies from `p0` give `p0 + p0 + p0 = 3p0`,
# `p0 + p0 - p0/2 = 1.5p0`, or `p0 - p0/2 - p0/2 = 0`.
@potts_model OCLCounters begin
    @kinds medium seg
    @parameters begin
        λ = 0.1
        v0 = 16384.0
    end
    @variables begin
        gain(cell) = 0.0
        loss(cell) = 0.0
        net(cell) = 0.0
        r(cell) = 1.0
    end
    @lattice Lattice((256, 256); boundary = Periodic(), neighborhood = Moore(1))
    @energy cells => λ * (volume - v0)^2
    @on_copy begin
        gain[new] += 1
        loss[old] -= 1
        net[new] ~ net[new] + 1
        net[old] ~ net[old] - 1
        r[new] *= 2
        r[old] /= 2
    end
    # each MCS starts `r` at 1, so a saved state holds the stores of one MCS
    @before_mcs r ~ 1.0
    @sweep Metropolis(; temperature = 50.0)
end

# Two layouts:
# - `:stripes`, for the sums: two cells in vertical stripes 2 sites wide. Every site is on
#   a boundary, so every block of every phase copies into one of the two cells: about
#   9000 copies into each cell per MCS (many CPU workgroups; many device lanes). The
#   volumes swing by about ±1500, so `r` leaves the float range here and is not checked.
# - `:tiles`, for `r`: four 128² cells tile the lattice, about 350 copies into each cell
#   per MCS. Within an MCS, `r`'s exponent follows the volume change, plus the copies
#   whose store a later store overwrote. On the device the exponent drifts down, likely
#   because a wavefront issues its `r[old]` stores after its `r[new]` stores, so halvings
#   win (without the reset, `r` underflows to 0 within 7 MCS). Measured in one MCS: -50
#   to 1 on ROCm, -47 to 54 on four CPU threads, inside the Float32 normal range (±126).
function ocl_counters_problem(layout; T = Float64, mcs = 20, seed = 5)
    if layout === :stripes
        σ = Int32[isodd((j - 1) ÷ 2) ? 2 : 1 for i in 1:256, j in 1:256]
        n, ps = 2, [:λ => 0.001, :v0 => 32768.0]
    else
        σ = zeros(Int32, 256, 256)
        σ[1:128, 1:128] .= 1
        σ[129:256, 1:128] .= 2
        σ[1:128, 129:256] .= 3
        σ[129:256, 129:256] .= 4
        n, ps = 4, [:λ => 0.1, :v0 => 16384.0]
    end
    return PottsProblem(
        OCLCounters(; name = :c), [ownership => σ, kind => fill(:seg, n), ps...],
        (0, mcs); T, seed
    )
end

# a value that `*= 2` and `/= 2` write from 1: a finite power of two
ocl_written(x) = isfinite(x) && x > 0 && significand(x) == 1

# Per saved state of `sol`: the cells whose counted change is not their volume change
# (`gain + loss`, `net`), and the values of `r` that no copy wrote
function ocl_counter_misses(sol)
    v0 = Array(sol.u[1].cell.volume)
    return map(sol.u) do u
        dv = Array(u.cell.volume) .- v0
        g = Array(u.cell.gain) .+ Array(u.cell.loss)
        (;
            sum = findall(g .!= dv), net = findall(Array(u.cell.net) .!= dv),
            r = filter(!ocl_written, Array(u.cell.r)),
        )
    end
end

# A transfer: each copy moves the share `c[old] / volume[old]` of the losing cell's
# content into the gaining cell, and dilutes the losing cell by `(V - 1)/V`. The column
# holds a sum (`c[new] += …`), so the dilution `c[old] *= …` adds too (D-391 as amended
# 2026-12-10), and every copy conserves the total `Σc` to first order. `moves` counts the
# copies. With per-write stores, a dilution that stores over a concurrent add of
# another copy erases that add: the total loses about `c/V` each time.
@potts_model OCLTransfer begin
    @kinds medium seg
    @parameters begin
        λ = 0.1
        v0 = 16384.0
    end
    @variables begin
        c(cell) = 1.0
        moves(cell) = 0.0
    end
    @lattice Lattice((256, 256); boundary = Periodic(), neighborhood = Moore(1))
    @energy cells => λ * (volume - v0)^2
    @on_copy begin
        c[new] += c[old] / max(volume[old], 1)
        c[old] *= 1 - 1 / max(volume[old], 1)
        moves[new] += 1
    end
    @sweep Metropolis(; temperature = 50.0)
end

function ocl_transfer_problem(layout; T = Float64, mcs = 20, seed = 5)
    if layout === :stripes
        σ = Int32[isodd((j - 1) ÷ 2) ? 2 : 1 for i in 1:256, j in 1:256]
        n, ps = 2, [:λ => 0.001, :v0 => 32768.0]
    else
        σ = zeros(Int32, 256, 256)
        σ[1:128, 1:128] .= 1
        σ[129:256, 1:128] .= 2
        σ[1:128, 129:256] .= 3
        σ[129:256, 129:256] .= 4
        n, ps = 4, [:λ => 0.1, :v0 => 16384.0]
    end
    return PottsProblem(
        OCLTransfer(; name = :t),
        [ownership => σ, kind => fill(:seg, n), :c => collect(1.0:n), ps...],
        (0, mcs); T, seed
    )
end

# The largest relative drift of the total `Σc` over the saved states of a transfer run,
# and its tolerance. In exact arithmetic each copy moves `c1/V` into `new` and adds
# `c2 (1 - 1/V) - c2 = -c2/V` to `old`, where `c1` and `c2` are this copy's two loads of
# `c[old]` (one per write). The total changes by `(c1 - c2)/V`: zero unless another copy
# changes `c[old]` between the two loads, and then at most `k c/V²` for `k` such copies,
# second order in `1/V`. What remains is rounding, a few units in the last place per copy;
# the errors of `N` copies add as a random walk, `≈ √N eps(T)` of the total (measured:
# 0.9 to 2.4 times that on four threads in Float32 and Float64 on the NucBox). The
# second-order term depends on how often a thread is interrupted between its two loads, so
# it varies by machine: 3.8e-6 of the total on a GitHub-hosted runner in Float64. The
# tolerance is 10 times the rounding term plus 1e-4 for it. A dilution stored over a
# concurrent add instead loses about `c/V` per lost add: 0.2 % to 17 % of the total on the
# per-write rule (4d0aec93d), at least 20 times the tolerance.
function ocl_transfer_drift(sol)
    total(u) = sum(Float64, Array(u.cell.c))
    c0 = total(sol.u[1])
    drift = maximum(u -> abs(total(u) - c0) / c0, sol.u)
    n = sum(Float64, Array(sol.u[end].cell.moves))
    T = eltype(sol.u[1].cell.c)
    return (; drift, tol = 10 * sqrt(n) * eps(T) + 1.0e-4, moves = n)
end

include(joinpath(@__DIR__, "shared", "export_visible.jl"))
end

@testitem "lockless on-copy writes: a column with a sum adds, from one load; other \
           columns store (#229, #236)" setup = [OnCopyLocklessSetup] tags = [
    :potts, :cell_refs,
] begin
    using PottsDynamics
    using PottsDynamics: CorePotts
    # The rule (D-391, amended 2026-12-10): a write is a sum when its right side is a `+`
    # call with the self-read `x[idx]` as one bare term, read through that index in no
    # other term. Symbolics stores `a - b` as `a + (-1)b`, so `-=` and `n[new] - e` keep
    # the self-read bare and are sums; `e - n[new]` holds `(-1)n[new]`, a product. If any
    # write of a column is a sum, every self-reading write of that column adds its change
    # on the lockless checkerboard; in a column with no sum, every write is a plain store.
    @potts_model OCLForms begin
        @kinds medium seg
        @variables begin
            inc(cell) = 0.0
            dec(cell) = 0.0
            minus(cell) = 0.0
            three(cell) = 0.0
            cross(cell) = 0.0
            dil(cell) = 0.0
            refl(cell) = 0.0
            twice(cell) = 0.0
            pick(cell) = 0.0
            dup(cell) = 0.0
            mn(cell) = 0.0
            half(cell) = 0.0
            w(cell) = 0.0
        end
        @lattice Lattice((12, 12); boundary = Closed(), neighborhood = Moore(1))
        @energy cells => (volume - 9)^2
        @on_copy begin
            inc[new] += 1                         # Pre(inc[new]) + 1: a sum
            dec[new] -= w[old]                    # Pre(dec[new]) + (-1)w[old]: a sum
            minus[new] ~ minus[new] - 1           # minus[new] + (-1): a sum
            three[new] ~ three[new] + w[old] + w[new]           # three terms: a sum
            cross[new] ~ cross[new] + cross[old]  # reads the other row too: a sum
            dil[new] += w[old]                    # a sum, so the column adds,
            dil[old] *= 0.5                       # and so does this dilution
            refl[new] ~ 1 - refl[new]             # (-1)refl[new], a product: stores
            twice[new] ~ 2 * twice[new] + 1       # 2twice[new], a product: stores
            pick[new] ~ ifelse(pick[new] > 0, pick[new] + 1, 0.0)   # no `+` call: stores
            dup[new] ~ dup[new] + dup[new] * w[old]                 # read twice: stores
            mn[new] ~ min(mn[new], mn[old])       # stores
            half[new] /= 2                        # Pre(half[new]) / 2: stores
        end
        @sweep Metropolis(; temperature = 8.0)
    end
    paths = ocl_paths(OCLForms(; name = :f))
    @test sort!([x.col for x in paths.adds]) ==
        [:cross, :dec, :dil, :dil, :inc, :minus, :three]
    @test paths.stores == Set([:refl, :twice, :pick, :dup, :mn, :half])
    # #229: each add reads its own cell only through `pre`, the one load of the cell. A
    # read of the column at the other cell (`cross[old]`) stays a live read
    for x in paths.adds
        @test !ocl_contains(x.v, :(PottsDynamics._cellval(st.cell.$(x.col), $(x.j))))
        @test ocl_contains(x.v, x.pre_name)
        @test ocl_contains(x.pre, :(st.cell.$(x.col)))
    end
    crossed = only(filter(x -> x.col === :cross, paths.adds))
    @test crossed.j === :new
    @test ocl_contains(crossed.v, :(PottsDynamics._cellval(st.cell.cross, old)))
    # One copy 2 → 1 (cell 1 gains a site of cell 2), committed once in the context of
    # SequentialCPM and once in the lockless one: in both, every form writes its value
    σ = zeros(Int32, 12, 12)
    σ[2:4, 2:4] .= 1
    σ[5:7, 2:4] .= 2
    stored = [:refl, :twice, :pick, :dup, :half, :inc, :dec, :minus, :three, :dil]
    prob = PottsProblem(
        OCLForms(; name = :f),
        [
            ownership => σ, kind => [:seg, :seg], :w => [2.0, 5.0],
            (stored .=> Ref([0.25, 3.0]))..., :cross => [0.5, 3.0], :mn => [3.0, 0.25],
        ],
        (0, 2)
    )
    lat = prob.lattice
    t = LinearIndices(σ)[5, 3]
    prop = CorePotts.Proposal(
        t, LinearIndices(σ)[4, 3], CorePotts.coordinates(lat, t), 1, Int32(2), Int32(1)
    )
    ctx0 = PottsDynamics._host_ctx(prob)
    @test !CorePotts._lockless(ctx0)
    for ctx in (ctx0, merge(ctx0, (; lockless = true)))
        u = deepcopy(prob.u0)
        u.ownership[prop.target] = prop.new
        prob.f.commit!(u, prob.p, prop, ctx)
        cl = u.cell
        @test (cl.inc[1], cl.dec[1], cl.minus[1], cl.three[1]) == (1.25, -4.75, -0.75, 7.25)
        @test cl.cross[1] == 0.5 + 3.0
        @test (cl.dil[1], cl.dil[2]) == (0.25 + 5.0, 3.0 * 0.5)
        @test (cl.refl[1], cl.twice[1], cl.pick[1], cl.dup[1]) == (0.75, 1.5, 1.25, 1.5)
        @test (cl.mn[1], cl.half[1]) == (0.25, 0.125)
    end
    # SequentialCPM runs every form
    @test Symbol(solve(prob, SequentialCPM()).retcode) === :Success
end

@testitem "threaded checkerboard: contended sums count every copy, a transfer is \
           conserved, `*= 2` stores a written value (#229, #236)" setup = [
    OnCopyLocklessSetup,
] tags = [:multithreaded] begin
    Threads.nthreads() >= 4 ||
        error("This testitem requires at least 4 Julia threads \
            (got $(Threads.nthreads())); run GROUP=Multithreaded with `julia -t 4`")
    using PottsDynamics
    # many workgroups per phase on four threads: copies into one cell commit at once
    sums = solve(ocl_counters_problem(:stripes; mcs = 40), CheckerboardCPM(); saveat = 1)
    @test Symbol(sums.retcode) === :Success
    @test all(m -> isempty(m.sum) && isempty(m.net), ocl_counter_misses(sums))
    # the copies ran: about 9000 into each cell per MCS
    @test all(>(10^5), Array(sums.u[end].cell.gain))
    stores = solve(ocl_counters_problem(:tiles; mcs = 20), CheckerboardCPM(); saveat = 1)
    @test Symbol(stores.retcode) === :Success
    misses = ocl_counter_misses(stores)
    @test all(m -> isempty(m.r), misses)
    @test all(m -> isempty(m.sum) && isempty(m.net), misses)
    @test any(!=(1.0), Array(stores.u[end].cell.r))
    # a transfer whose dilution adds, as its column holds a sum: the total is conserved
    for T in (Float64, Float32)
        moved = solve(
            ocl_transfer_problem(:stripes; T, mcs = 20), CheckerboardCPM(); saveat = 1
        )
        @test Symbol(moved.retcode) === :Success
        d = ocl_transfer_drift(moved)
        @test d.drift <= d.tol
        @test d.moves > 10^5
    end
end

@testitem "device checkerboard: contended sums count every copy, a transfer is \
           conserved, `*= 2` stores a written value (#229, #236)" setup = [
    OnCopyLocklessSetup,
] tags = [:potts, :cell_refs, :device] begin
    @testset "device checkerboard: contended on-copy sums and stores (#229, #236)" begin
        if isdefined(@__MODULE__, :PottsDevices) && PottsDevices.on_device()
            backend = PottsDevices.device_backend()
            # Each run is checked against its own oracle only (D-359, D-370). Float32
            # counts are exact up to 2^24, above the copies of these runs
            sums = solve(
                ocl_counters_problem(:stripes; T = Float32, mcs = 40), CheckerboardCPM();
                backend, saveat = 1
            )
            @test Symbol(sums.retcode) === :Success
            @test all(m -> isempty(m.sum) && isempty(m.net), ocl_counter_misses(sums))
            @test all(>(10^5), Array(sums.u[end].cell.gain))
            stores = solve(
                ocl_counters_problem(:tiles; T = Float32, mcs = 20), CheckerboardCPM();
                backend, saveat = 1
            )
            @test Symbol(stores.retcode) === :Success
            misses = ocl_counter_misses(stores)
            @test all(m -> isempty(m.r), misses)
            @test all(m -> isempty(m.sum) && isempty(m.net), misses)
            @test any(!=(1.0f0), Array(stores.u[end].cell.r))
            # a transfer whose dilution adds: the total is conserved
            moved = solve(
                ocl_transfer_problem(:stripes; T = Float32, mcs = 20), CheckerboardCPM();
                backend, saveat = 1
            )
            @test Symbol(moved.retcode) === :Success
            d = ocl_transfer_drift(moved)
            @test d.drift <= d.tol
            @test d.moves > 10^5
        else
            @test_skip "device (POTTS_GPU=metal|rocm)"
        end
    end
end

# The commit primitives that take the context (PR #319): in the context of
# SequentialCPM (no `lockless` entry) one copy commits at a time, so `commit_volume!` and
# `commit_contact_pairs!` load and store; in the lockless one they add atomically and take
# a new partner's slot by compare-and-swap. Both commit one copy to the same state.
@testitem "SequentialCPM commits volume and contact pairs without atomics" setup = [
    OnCopyLocklessSetup,
] tags = [:potts, :cell_refs] begin
    using PottsDynamics: CorePotts
    using InteractiveUtils: code_llvm
    C = CorePotts
    lat = C.Lattice((8, 8))
    σ = zeros(Int32, 8, 8)
    σ[2:4, 2:4] .= 1
    σ[5:7, 2:4] .= 2
    σ[2:4, 5:7] .= 3
    m = C.init_moments(σ, lat, 3)
    ps = C.contact_pair_state(σ, lat, C.Moore(1), 3; degree = 8, anchor = m.anchor)
    st0 = C.initial_state(σ, [1, 1, 1]; cell = merge(m, ps.cell), model = ps.model)
    seq = (; lattice = lat, contact_pairs = C.relation(C.ContactPairs(C.Moore(1)), lat))
    cb = merge(seq, (; lockless = true))
    @test !C._lockless(seq) && C._lockless(cb)
    # cell 1 takes the site (5, 3) of cell 2
    t = LinearIndices(σ)[5, 3]
    prop = C.Proposal(
        t, LinearIndices(σ)[4, 3], C.coordinates(lat, t), 1, Int32(2), Int32(1)
    )
    ir_check = raw"""
    let C = CorePotts
        lat = C.Lattice((8, 8))
        σ = zeros(Int32, 8, 8)
        σ[2:4, 2:4] .= 1
        σ[5:7, 2:4] .= 2
        σ[2:4, 5:7] .= 3
        m = C.init_moments(σ, lat, 3)
        ps = C.contact_pair_state(σ, lat, C.Moore(1), 3; degree = 8, anchor = m.anchor)
        st0 = C.initial_state(σ, [1, 1, 1]; cell = merge(m, ps.cell), model = ps.model)
        seq = (;
            lattice = lat,
            contact_pairs = C.relation(C.ContactPairs(C.Moore(1)), lat),
        )
        cb = merge(seq, (; lockless = true))
        t = LinearIndices(σ)[5, 3]
        prop = C.Proposal(
            t, LinearIndices(σ)[4, 3], C.coordinates(lat, t), 1, Int32(2), Int32(1)
        )
        ir(f, types) = sprint(io -> code_llvm(io, f, types; debuginfo = :none))
        # an atomic add, a compare-and-swap, or an atomic load or store of a value (Julia's
        # own field loads of the mutable state are `load atomic ptr … unordered`)
        atomic = r"atomicrmw|cmpxchg|(load|store) atomic i\d+"
        vol(ctx) = ir(C.commit_volume!, typeof.((st0, nothing, prop, ctx)))
        pairs(ctx) = ir(C.commit_contact_pairs!, typeof.((st0, ctx, prop)))
        (
            !occursin(atomic, vol(seq)) && !occursin(atomic, pairs(seq)),
            occursin("atomicrmw", vol(cb)),
            occursin("atomicrmw", pairs(cb)) && occursin("cmpxchg", pairs(cb)),
        )
    end
    """
    seq_ok, cb_vol_ok, cb_pairs_ok = if Base.JLOptions().code_coverage == 0
        include_string(@__MODULE__, ir_check)
    else
        # `--code-coverage` adds `atomicrmw add` counter bumps to every line in `src/`,
        # matching `atomic`; inspect un-instrumented IR in a coverage-free child.
        child = "using PottsDynamics: CorePotts\nusing InteractiveUtils: code_llvm\n" *
            "println(join((" * ir_check * "), ' '))"
        out = read(
            `$(Base.julia_cmd()) --startup-file=no --code-coverage=none
                --project=$(Base.active_project()) -e $child`,
            String
        )
        parse.(Bool, split(strip(out)))
    end
    @test seq_ok
    # control: the lockless context keeps its atomic adds and the slot's compare-and-swap
    @test cb_vol_ok
    @test cb_pairs_ok
    function commit(ctx)
        st = deepcopy(st0)
        st.ownership[t] = prop.new
        C.commit_volume!(st, nothing, prop, ctx)
        C.commit_moments!(st.cell, ctx, prop)
        C.commit_contact_pairs!(st, ctx, prop)
        return st
    end
    s, l = commit(seq), commit(cb)
    @test s.cell.volume == l.cell.volume == Int32[10, 8, 9]
    for k in (:pair_cell, :pair_count, :pair_sum)
        @test getfield(s.cell, k) == getfield(l.cell, k)
    end
    @test s.model[C.PAIR_STATUS] == l.model[C.PAIR_STATUS] == UInt32[0]
    # the counts of the state after the copy, from scratch
    fresh = C.contact_pair_state(s.ownership, lat, C.Moore(1), 3; degree = 8).cell
    @test all(
        C.pair_contacts(s.cell, a, b) == C.pair_contacts(fresh, a, b)
            for a in 1:3, b in 1:3 if a != b
    )
end
