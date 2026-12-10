# Lockless `@on_copy` cell writes on CheckerboardCPM (D-391 and its amendment of
# 2026-12-10). A sum that reads the written cell once, as a bare term (`+=`, `-=`,
# `n[new] ± e`), adds this copy's change atomically, and the change is computed from one
# load of the cell (#229). Every other self-reading write is a plain store (#236).

@testsetup module OnCopyLocklessSetup
using Potts, Test
isdefined(@__MODULE__, :PottsDevices) || include(joinpath(@__DIR__, "shared", "devices.jl"))

# The additive writes of the generated commit of `sys`: for each call
# `CorePotts.oncopy_cell!(st.cell.x, j, v, pre, ctx)`, the column `x` and the code
# assigned to `v` and to `pre`
function ocl_adds(sys)
    code = Potts.generated_code(sys).commit!
    assigned = Dict{Symbol, Any}()
    calls = Tuple{Symbol, Symbol, Symbol}[]
    function visit(x)
        x isa Expr || return
        if x.head === :(=) && x.args[1] isa Symbol
            assigned[x.args[1]] = x.args[2]
        elseif x.head === :call && x.args[1] == :(CorePotts.oncopy_cell!)
            col = x.args[2].args[2].value
            push!(calls, (col, x.args[4], x.args[5]))
        end
        foreach(visit, x.args)
        return
    end
    visit(code)
    return [
        (; col, v = assigned[v], pre = assigned[pre], pre_name = pre)
            for (col, v, pre) in calls
    ]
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
#   9000 copies into each cell per MCS (four CPU workgroups; many device lanes). The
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

include(joinpath(@__DIR__, "shared", "export_visible.jl"))
end

@testitem "lockless on-copy writes: sums add from one load; other self-reads store \
           (#229, #236)" setup = [OnCopyLocklessSetup] tags = [:potts, :cell_refs] begin
    using Potts
    using Potts: CorePotts
    # The rule (D-391, amended 2026-12-10): a cell write adds its change on the lockless
    # checkerboard only when its right side is a `+` call with the self-read `x[idx]` as
    # one bare term, read nowhere else. Symbolics stores `a - b` as `a + (-1)b`, so `-=`
    # and `n[new] - e` keep the self-read bare and add; `e - n[new]` holds `(-1)n[new]`,
    # a product, and stores.
    @potts_model OCLForms begin
        @kinds medium seg
        @variables begin
            inc(cell) = 0.0
            dec(cell) = 0.0
            minus(cell) = 0.0
            three(cell) = 0.0
            refl(cell) = 0.0
            twice(cell) = 0.0
            pick(cell) = 0.0
            dup(cell) = 0.0
            w(cell) = 0.0
        end
        @lattice Lattice((12, 12); boundary = Closed(), neighborhood = Moore(1))
        @energy cells => (volume - 9)^2
        @on_copy begin
            inc[new] += 1                         # Pre(inc[new]) + 1: adds
            dec[new] -= w[old]                    # Pre(dec[new]) + (-1)w[old]: adds
            minus[new] ~ minus[new] - 1           # minus[new] + (-1): adds
            three[new] ~ three[new] + w[old] + w[new]           # three terms: adds
            refl[new] ~ 1 - refl[new]             # (-1)refl[new], a product: stores
            twice[new] ~ 2 * twice[new] + 1       # 2twice[new], a product: stores
            pick[new] ~ ifelse(pick[new] > 0, pick[new], 1.0)   # no `+` call: stores
            dup[new] ~ dup[new] + dup[new] * w[old]             # read twice: stores
        end
        @sweep Metropolis(; temperature = 8.0)
    end
    adds = ocl_adds(OCLForms(; name = :f))
    @test Set(x.col for x in adds) == Set([:inc, :dec, :minus, :three])
    # #229: the value reads the column only through `pre`, the one load of the cell
    for x in adds
        @test !ocl_contains(x.v, :(st.cell.$(x.col)))
        @test ocl_contains(x.v, x.pre_name)
        @test ocl_contains(x.pre, :(st.cell.$(x.col)))
    end
    # every form gives the written value when copies run one at a time (SequentialCPM)
    σ = zeros(Int32, 12, 12)
    σ[2:4, 2:4] .= 1
    σ[5:7, 2:4] .= 2
    init = [:inc, :dec, :minus, :three, :refl, :twice, :pick, :dup] .=> Ref([0.5, 3.0])
    prob = PottsProblem(
        OCLForms(; name = :f),
        [ownership => σ, kind => [:seg, :seg], :w => [2.0, 5.0], init...], (0, 2)
    )
    sol = solve(prob, SequentialCPM())
    @test Symbol(sol.retcode) === :Success
    # one copy 1 → 2 committed on the lockless context: the adds count this copy's change,
    # the stores write their value
    u = deepcopy(prob.u0)
    ctx = merge(Potts._host_ctx(prob), (; lockless = true))
    lat = prob.lattice
    t = CartesianIndex(5, 3)
    s = CartesianIndex(4, 3)
    x = CorePotts.coordinates(lat, LinearIndices(σ)[t])
    prop = CorePotts.Proposal(
        LinearIndices(σ)[t], LinearIndices(σ)[s], x, 1, Int32(2), Int32(1)
    )
    u.ownership[prop.target] = prop.new
    prob.f.commit!(u, prob.p, prop, ctx)
    cl = u.cell
    @test (cl.inc[1], cl.dec[1], cl.minus[1], cl.three[1]) == (1.5, -4.5, -0.5, 7.5)
    @test (cl.refl[1], cl.twice[1], cl.pick[1], cl.dup[1]) == (0.5, 2.0, 0.5, 3.0)
end

@testitem "threaded checkerboard: contended sums count every copy; `*= 2` stores a \
           written value (#229, #236)" setup = [OnCopyLocklessSetup] tags = [
    :multithreaded,
] begin
    Threads.nthreads() >= 4 ||
        error("This testitem requires at least 4 Julia threads \
            (got $(Threads.nthreads())); run GROUP=Multithreaded with `julia -t 4`")
    using Potts
    # four workgroups per phase on four threads: copies into one cell commit at once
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
end

@testitem "device checkerboard: contended sums count every copy; `*= 2` stores a \
           written value (#229, #236)" setup = [OnCopyLocklessSetup] tags = [
    :potts, :cell_refs, :device,
] begin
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
        else
            @test_skip "device (POTTS_GPU=metal|rocm)"
        end
    end
end
