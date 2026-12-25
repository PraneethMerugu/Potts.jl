"""
Symbolic cellular Potts modeling on ModelingToolkit and SciML.

Models are authored as a global Hamiltonian with `@potts_model` (see
`docs/design/AUTHORING.md`); `mtkcompile` derives the energy change of a copy and
`PottsProblem` generates the `CorePotts` functions. The numerical layer is re-exported.
"""
module PottsDynamics

# First, on purpose: Symbolics loads before CorePotts' KernelAbstractions stack, whose CEnum
# (through GPUCompiler and LLVM) would invalidate the cached `Symbolics.__init__`, which
# then recompiled at every load (1.5 s of `using PottsDynamics`; see LatticePDE).
using Symbolics: Symbolics, Num
using ADTypes: AutoFiniteDiff
using ConstructionBase: ConstructionBase
# The bare `using CorePotts` only backs the re-export loop below (`export $name` needs each
# exported CorePotts name to resolve in PottsDynamics); every name PottsDynamics itself uses
# is listed explicitly on the next line (ExplicitImports).
using CorePotts
using CorePotts: CorePotts, Footprint, Lattice, embed, PottsProblem, Periodic, Closed,
    Moore, init, solve, step!, saturating, saturating_linear,
    ownership
# the compile workload's `@potts_model` body names these (precompile.jl)
using CorePotts: Metropolis, RandomPlane, VonNeumann
using JumpProcesses: JumpProcesses
using KernelAbstractions: KernelAbstractions
using LatticeFields: LatticeFields, isfatal, fieldplot, fieldplot!
using LatticeFields.Problems: ExplicitEuler, ExplicitMap, LatticeNewton, BackwardEuler,
    CrankNicolson, BDF2, QuasiSteady, FieldGroups,
    AbstractFieldAlgorithm,
    substep_counts, steady_fields, field_series, field_report
using LatticeFields.Solvers: LatticePCG, LatticeGMRES, LatticeMultigrid, LatticeBlockSolve,
    VCycle
using LatticePDE: LatticePDE, laplacian, value_at, ismember, Coarse
using LinearAlgebra: Symmetric, eigen, svdvals
using ModelingToolkitBase: ModelingToolkitBase, Differential, Equation, Pre, @named,
    mtkcompile, complete, compose, extend
using PrecompileTools: PrecompileTools
using RuntimeGeneratedFunctions: RuntimeGeneratedFunctions
using SciMLBase: SciMLBase
using SciMLStructures: SciMLStructures
using SimpleNonlinearSolve: SimpleNonlinearSolve, SimpleNewtonRaphson
using StableRNGs: StableRNG
using StaticArrays: StaticArrays, SMatrix, SVector
using SymbolicUtils: SymbolicUtils, iscall, operation, arguments, issym
using SymbolicIndexingInterface: SymbolicIndexingInterface
# Last, on purpose (D-138): GeometryBasics' `OffsetInteger` `convert` methods invalidate the
# symbolic stack's cached code when GeometryBasics loads before it (`using PottsDynamics`
# 4.8 → 6.2 s; 4.9 s from here). Later dependencies go above this line.
using GeometryBasics: HyperSphere, Point

RuntimeGeneratedFunctions.init(@__MODULE__)

"""
    PottsDynamics.t

The time of a model: ModelingToolkit's unitless independent variable
(`ModelingToolkitBase.t_nounits`). One MCS is `mcs_duration` units of it (default 1). Cell
and model ODEs and the fields are written in it: `@variables x(PottsDynamics.t)`,
`PottsDynamics.D(x) ~ …`. `using PottsDynamics.Fields` brings it in as `t`.

Public, not exported: `t` is a common name.
"""
const t = ModelingToolkitBase.t_nounits

"""
    PottsDynamics.D

The time derivative of ModelingToolkit, `Differential(t)` with the unitless time `t`
(`ModelingToolkitBase.D_nounits`), for cell and model ODEs: `D(x) ~ …`.

Public, not exported: `D` is a common name for a diffusion coefficient.
"""
const D = ModelingToolkitBase.D_nounits

for name in names(CorePotts)
    (name === :CorePotts || !Base.isexported(CorePotts, name)) || @eval export $name
end
export @potts_model, @named, PottsSystem, CompiledPottsSystem, mtkcompile, compose, extend,
    total_energy, energy_change, generated_code, observe, kind_names, Adaptive,
    ExplicitEuler, ExplicitMap, BackwardEuler, CrankNicolson, BDF2, QuasiSteady,
    LatticeNewton, FieldGroups, substep_counts, steady_fields, field_series, field_report,
    LatticePCG, LatticeGMRES, LatticeMultigrid, LatticeBlockSolve, Coarse
# the field plot, beside CorePotts' `pottsplot` (the methods are in Makie extensions)
export fieldplot, fieldplot!
# `LatticeMultigrid(; cycle = VCycle(ν₁, ν₂))` (not exported: a short name)
public VCycle
# the declared parameters and variables of a model (MTK's `parameters` lists the compiled
# ones); `RK4` (OrdinaryDiffEq exports a different `RK4`)
public declared_parameters, declared_variables, RK4

"""
    PottsCompileError(msg)

The exception thrown when lowering or compiling a `PottsSystem` rejects a model
expression or assignment that cannot run in the generated CPM kernels.

# Fields
- `msg::String`: the message, printed by `showerror`.

See also [`PottsSolveError`](@ref), [`CompiledPottsSystem`](@ref).
"""
struct PottsCompileError <: Exception
    msg::String
end
Base.showerror(io::IO, e::PottsCompileError) = print(io, e.msg)
public PottsCompileError

"""
    PottsSolveError(msg)

The exception thrown when [`PottsDynamics.anneal`](@ref) stops with non-finite dynamics and
cannot return a state.

# Fields
- `msg::String`: the message, printed by `showerror`.

See also [`PottsCompileError`](@ref).
"""
struct PottsSolveError <: Exception
    msg::String
end
Base.showerror(io::IO, e::PottsSolveError) = print(io, e.msg)
public PottsSolveError

include("seeds.jl")
include("draws.jl")
include("vocabulary.jl")
include("system.jl")
include("macro.jl")
include("lower.jl")
include("schedule.jl")
include("compile.jl")
include("sweep_spec.jl")
include("contact_folds.jl")
include("neighbor_folds.jl")
include("solvers.jl")
include("fields.jl")
include("field_components.jl")
include("field_vocabulary.jl")       # `using PottsDynamics.Fields`
# names the docs teach, public and not exported (D-395): the field vocabulary, the time,
# the time derivative and the name lookup of `@extend`
public Fields, t, D, lookup
include("codegen.jl")
include("problem.jl")
include("analysis.jl")
include("observed.jl")
include("compose.jl")
include("components.jl")
include("odes.jl")
include("initialization.jl")
include("precompile.jl")

# the kind names in the legends and on the axes of the Makie recipes (CorePotts' hook)
CorePotts._kind_names(m::PottsModelInfo) = kind_names(m)

"""
    kind

The built-in `kind`: the kind of a cell in model expressions, and the operating-point key
for the kinds of the cells.

In an operating point, `kind => kinds` gives one kind per cell, as names or numbers
(`[ownership => σ, kind => [:dark, :light, …]]`). In a model, `kind` reads the kind of the
cell in scope (`J[kind, neighbor_kind]`).

See also [`cluster`](@ref), [`layout`](@ref).
"""
const kind = B.kind
"""
    cluster

The built-in `cluster`: the cluster of a cell in model expressions, and the
operating-point key for the compartment clusters of the cells.

In an operating point, `cluster => ids` gives one entry per cell. Cells with equal entries
form one cluster (a compartment cell), and the default is every cell alone. For a model
without compartments, `PottsProblem` throws an `ArgumentError` on this key. In a model,
`cluster[owner] == cluster[neighbor_owner]` tests whether two sites belong to one cluster.
[`layout`](@ref) returns `cluster => ids` for a [`Group`](@ref).

See also [`kind`](@ref), [`Group`](@ref).
"""
const cluster = B.cluster
export kind, cluster

include("layouts.jl")
include("layouts_bands.jl")
# the initial-state vocabulary is opt-in: `using PottsDynamics.Layouts`
public Layouts
"""
    PottsDynamics.Layouts

The module of the initial-state vocabulary.

`using PottsDynamics.Layouts` brings these names into scope:

- [`layout`](@ref) and its layers: [`Tiling`](@ref), [`Scattered`](@ref),
  [`Border`](@ref), [`InsertUntil`](@ref) and [`overlay`](@ref).
- Shapes and point patterns: GeometryBasics' `HyperSphere`, `Circle`, `Sphere` and
  `Point`, the lattice [`Center`](@ref), [`RandomPoints`](@ref) and [`Voronoi`](@ref).
- Seed-and-grow and divisions: [`Eden`](@ref) and [`Splits`](@ref).
- Strict shapes, filled regions, translated copies and compartment groups:
  [`Interior`](@ref), [`Fill`](@ref), [`Objects`](@ref) and [`Group`](@ref).
- Bands and chains: the shapes [`Bar`](@ref) and [`Rod`](@ref) for random placement with
  `InsertUntil`, fiber bundles [`Fibers`](@ref) and chains of linked cells along polylines
  [`Chains`](@ref).
- [`AbstractLayout`](@ref), the supertype of a layer.

Each layout name is also public as `PottsDynamics.name`.
"""
module Layouts

    using ..PottsDynamics: AbstractLayout, Tiling, Scattered, Border, InsertUntil, overlay,
        layout, Center, RandomPoints,
        Voronoi, Eden, Splits, Interior, Fill, Objects, Group, Bar, Rod, Fibers, Chains
    using GeometryBasics: HyperSphere, Circle, Sphere, Point

    export AbstractLayout, Tiling, Scattered, Border, InsertUntil, overlay, layout
    export HyperSphere, Circle, Sphere, Point, Center, RandomPoints, Voronoi
    export Eden, Splits
    export Interior, Fill, Objects, Group
    export Bar, Rod, Fibers, Chains

end
# the layout words, also public on PottsDynamics; `set_column!` is the custom layer's seam
# for per-cell columns
public AbstractLayout, Tiling, Scattered, Border, InsertUntil, overlay, layout, Center,
    RandomPoints, Voronoi,
    Eden, Splits, Interior, Fill, Objects, Group, Bar, Rod, Fibers, Chains
public set_column!, link!
public points, layer_rng
# the layout extension API (D-091): `PottsDynamics.paint!(op::LayoutState, l, lat)`, the
# paint-state accessors and the lattice queries (`size(lat)` is Base's); `core_lattice(lat)`
public lattice, paint!, LayoutState, new_cell!, assign!, owner, kindof, ncells, record!,
    isperiodic, indomain,
    core_lattice, LatticeSpec
# measurements of a state beside `total_energy` (D-139)
public boundary_lengths, anneal
# a named set of kinds declared in `@kinds` (`g = (k, …)`); for programmatic `PottsSystem(;
# kind_classes)`
public KindClass
# the sweep as MTK-visible metadata (D-160): the Hamiltonian terms, the drives and the
# payload read with `ModelingToolkitBase.getmetadata(PottsDynamics.inner(sys),
# PottsDynamics.PottsSweepSpec, default)`
public hamiltonian, drives, PottsSweepSpec
# the container around MTK's System: the inner System, the field PDESystem, the payload;
# wrap_system and components (`compose` and `extend` are MTK's, exported above); the field
# bindings
public inner, fields, part, component, wrap_system, PottsPart, FieldBinding
# a plain PDESystem as the model's fields, its inputs bound to CPM expressions; the
# current values of those inputs, for SciML solvers of the PDESystem
public couple, field_inputs, is_kind
# the metadata key a model quantity carries (`[potts_entity = …]`) and its reader
public PottsEntity, get_potts_entity
# the model's cell and model ODEs as the MTK systems `mtkcompile` produced
public ode_system
# the model's cell and model initialization as MTK systems (`@initialization_equations`,
# D-170)
public initialization_system
# the update rules as written (D-164), with their cadence value and the contact-fold term
# they print
public updates, Every, count_contacts
# the lifecycle rules of `@divide`, `@transition`, `@remove` and `@create`, for models built
# without the macro
public divide, transition, remove, create

# The session token (D-130, `_SESSION_TOKEN` in solvers.jl), made at every load: `__init__`
# runs when PottsDynamics loads, never into the precompile image. It reads the clock and the
# process id, never a random number generator: loading PottsDynamics leaves the caller's
# global and task RNG states as they were, so a seeded run draws the same numbers with or
# without it.
function __init__()
    _SESSION_TOKEN[] = hash((time_ns(), getpid(), objectid(Ref(0))))
    Base.Experimental.register_error_hint(_renamed_hint, UndefVarError)
    return nothing
end

# A name renamed in v0.5 that a script may still use: the `UndefVarError` names the new
# one. The hint only adds to the message; the old name stays undefined (no shim, D-254).
const _RENAMED = Dict(
    :Frame => "`Border` (`Border(kind; width)`, from `using PottsDynamics.Layouts`)",
)
function _renamed_hint(io::IO, e::UndefVarError)
    new = get(_RENAMED, e.var, nothing)
    new === nothing ||
        print(io, "\nHint: PottsDynamics v0.5 renamed `", e.var, "` to ", new, ".")
    return nothing
end

end
