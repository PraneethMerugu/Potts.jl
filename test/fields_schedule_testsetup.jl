@testsetup module FieldsScheduleSetup
using PottsDynamics, Test

module FsSchedPDE
    using PottsDynamics
    include(joinpath(@__DIR__, "shared", "field_pde.jl"))
    using .FieldPDE
    @variables c(..) kA(..)::Bool [input = true]
    const C, KA = c(t, x, y), kA(t, x, y)
    function chemo()
        @parameters Dc = 0.2
        return pdesys(
            [Dt(C) ~ Dc * laplacian(C) + 0.5 * KA - 0.1 * C],
            [c(0, x, y) ~ 0.0], (24, 20), [C, KA], [Dc]
        )
    end
    # the same field on 120 × 100 sites: its fill phase runs over more than `HOST_GRAIN`
    function chemo_big()
        @parameters Dc = 0.2
        return pdesys(
            [Dt(C) ~ Dc * laplacian(C) + 0.5 * KA - 0.1 * C],
            [c(0, x, y) ~ 0.0], (120, 100), [C, KA], [Dc]
        )
    end
    function source()
        @parameters Dc = 0.2 s = 0.05
        return pdesys(
            [Dt(C) ~ Dc * laplacian(C) + s * KA],
            [c(0, x, y) ~ 0.0], (12, 10), [C, KA], [Dc, s]
        )
    end
end

const FD_THREADS_RUN = raw"""
using PottsDynamics
using PottsDynamics.ModelingToolkitBase: PDESystem, Differential, @variables, @parameters
using PottsDynamics.LatticePDE: laplacian, lattice_domain
@parameters x y Dc = 0.2
@variables c(..)
const FD_BIG = PDESystem([Differential(PottsDynamics.t)(c(PottsDynamics.t, x, y)) ~ Dc * laplacian(c(PottsDynamics.t, x, y))], [c(0, x, y) ~ 0.0],
    lattice_domain(PottsDynamics.t, (x, y), (120, 100)), [PottsDynamics.t, x, y], [c(PottsDynamics.t, x, y)], [Dc]; name = :fields)
@potts_model FdBig begin
    @kinds medium A
    @lattice Lattice((120, 100); boundary = Closed())
    @energy cells(A) => (volume - 4.0)^2
    @fields FD_BIG
    @sweep Metropolis(; temperature = 1.0)
end
function fd_threads_run()
    c0 = [sin(i / 7) * cos(j / 5) for i in 1:120, j in 1:100]
    prob = PottsProblem(FdBig(; name = :b), [ownership => zeros(Int32, 120, 100), kind => Symbol[], :c => c0], (0, 20);
        field_solver = ExplicitEuler())
    integ = init(prob, SequentialCPM(); save_start = false, save_end = false, save_everystep = false)
    step!(integ); step!(integ)
    return minimum(_ -> (@allocated step!(integ)), 1:3)
end
print(Threads.nthreads(), " ", fd_threads_run())
"""

@potts_model FdChemo begin
    @kinds medium A
    @parameters χ = 400.0
    @lattice Lattice((24, 20); boundary = Closed())
    @energy cells(A) => (volume - 16.0)^2
    @fields c = FsSchedPDE.chemo() (FsSchedPDE.kA => kind == A)
    @drive Chemotaxis(c; strength = χ, kinds = (A,))
    @sweep Metropolis(; temperature = 4.0)
end

@potts_model _FdChemoSched begin
    @structural_parameters mode = :plain
    @extend base = FdChemo()
    if mode === :plain
        @schedule sweep, fields
    elseif mode === :split
        @schedule repeat(4, sweep(fraction = 1 // 4), after_mcs), fields
    elseif mode === :inter
        @schedule repeat(4, sweep(fraction = 1 // 4), fields)
    else
        throw(ArgumentError("unknown _FdChemoSched mode: $mode"))
    end
end

FdChemoPlain(; name = :FdChemoPlain, kw...) = _FdChemoSched(; mode = :plain, name, kw...)
FdChemoSplit(; name = :FdChemoSplit, kw...) = _FdChemoSched(; mode = :split, name, kw...)
FdChemoInter(; name = :FdChemoInter, kw...) = _FdChemoSched(; mode = :inter, name, kw...)

@potts_model _FdSourceBase begin
    @kinds medium A[frozen]
    @lattice Lattice((12, 10); boundary = Closed())
    @energy cells(A) => (volume - 4.0)^2
    @fields FsSchedPDE.source() (FsSchedPDE.kA => kind == A)
    @sweep Metropolis(; temperature = 1.0)
end

@potts_model FdSourceInter begin
    @extend base = _FdSourceBase()
    @schedule repeat(4, sweep(fraction = 1 // 4), fields)
end

# a field with a filled input (`kA`) on 120 × 100 sites: the fill phase (a site phase that
# reads the state) and the field step are host loops above `HOST_GRAIN`, threaded at 2 or
# more threads
@potts_model FdChemoBig begin
    @kinds medium A
    @parameters χ = 400.0
    @lattice Lattice((120, 100); boundary = Closed())
    @energy cells(A) => (volume - 16.0)^2
    @fields c = FsSchedPDE.chemo_big() (FsSchedPDE.kA => kind == A)
    @drive Chemotaxis(c; strength = χ, kinds = (A,))
    @sweep Metropolis(; temperature = 4.0)
end
function fd_chemo_big_op()
    σ = zeros(Int32, 120, 100)
    for (k, (i, j)) in enumerate(((10, 10), (60, 50), (100, 80), (30, 70)))
        σ[i:(i + 3), j:(j + 3)] .= k
    end
    c0 = [0.01 * i for i in 1:120, j in 1:100]
    return [ownership => σ, kind => fill(:A, 4), :c => c0]
end

function fd_chemo_op()
    σ = zeros(Int32, 24, 20)
    σ[5:8, 5:8] .= 1
    σ[14:17, 10:13] .= 2
    return [ownership => σ, kind => [:A, :A], :c => [0.05 * i for i in 1:24, j in 1:20]]
end

@potts_model MomentVetoBase begin
    @kinds medium A
    @variables x0(cell) = 0.0
    @lattice Lattice((24, 24))
    @energy cells => (volume - 40.0)^2
    @constraint connectivity(A; rule = Global(; window = 1))
    @after_mcs x0 ~ centroid(1)
    @sweep Metropolis(; temperature = 4.0)
end

@potts_model _MomentVetoRun begin
    @structural_parameters split = false
    @extend base = MomentVetoBase()
    if split
        @schedule repeat(4, sweep(fraction = 1 // 4)), after_mcs
    else
        @schedule sweep, after_mcs
    end
end

function MomentVetoPlain(; name = :MomentVetoPlain, kw...)
    return _MomentVetoRun(;
        split = false, name,
        kw...
    )
end
function MomentVetoSplit(; name = :MomentVetoSplit, kw...)
    return _MomentVetoRun(;
        split = true, name,
        kw...
    )
end

include(joinpath(@__DIR__, "shared", "export_visible.jl"))
end
