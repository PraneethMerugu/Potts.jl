# [Constraints: `@constraint`](@id manual-constraint)

A **constraint** rejects a copy attempt outright when it does not hold, before the
Metropolis test. Each line is a condition in the copy scope (the names of
[Drives](@ref manual-drive)), or one of the built-in rules:

| Statement | Meaning |
|---|---|
| `connectivity(k₁, k₂, …; rule = Local())` | the losing cell (of these kinds; all kinds if none) stays locally connected around the target; see [Connectivity](@ref manual-connectivity) for the rules (`Local()`, `ArcOrPair()`, `Simple()`) and the soft form in `@drive` |
| `no_extinction` | no copy takes a cell's last site, so cells never disappear |
| `FreezeMotion(k₁, k₂, …; when = c -> cond)` | no copy changes a frozen cell: a cell of these kinds (any cell if none) for which `when(c)` holds (always without `when`) |
| any condition | e.g. `kind[target] != wall` or `volume[old] > 5` |

`FreezeMotion` is Morpheus's plugin of that name. It expands to
`!(frozen(new) | frozen(old))` with `frozen(c) = (kind[c] ∈ kinds) & when(c)`, so a
frozen cell neither gains nor loses sites. `when` is a function of the cell, for example
`c -> volume[c] > 100` or `c -> mcs >= 500`. A `[frozen]` kind is a static obstacle
instead: the sweep never moves its sites.

Conditions follow the rules of drives: `rand()` and `integral` are not allowed; keep an
integral in a cell variable updated `@before_mcs` and read it as `s[new]`, `s[old]` (see
[Drives](@ref manual-drive)).

The connectivity rules read the target's neighbor shell, whatever the model's
neighborhood: the 8 surrounding sites on a square lattice, the 6 on a hexagonal one, the 26
on a cubic 3D one. They, their soft form (`@drive connectivity(k; rule, penalty)`), the
Boolean `connected(old; rule)` and the shell folds `pieces` and `distinct` are described on
the [Connectivity](@ref manual-connectivity) page, with a mapping from other frameworks.

```@example constraint
using PottsDynamics
using PottsDynamics.Layouts

@potts_model Fragile begin
    @structural_parameters begin
        connected = true
    end
    @kinds medium cell
    @lattice Lattice((40, 40); neighborhood = Moore(1))
    @energy begin
        cells(cell) => 0.2 * (volume - 60.0)^2
        contacts => 2.0 * (kind != neighbor_kind)
    end
    if connected
        @constraint connectivity(cell)
    end
    @sweep Metropolis(; temperature = 30.0)
end

# number of pieces of cell 1, on 4-neighbor steps
function npieces(σ, c)
    seen = falses(size(σ)); n = 0
    for x in CartesianIndices(σ)
        (σ[x] == c && !seen[x]) || continue
        n += 1; stack = [x]; seen[x] = true
        while !isempty(stack)
            y = pop!(stack)
            for d in (CartesianIndex(1, 0), CartesianIndex(-1, 0), CartesianIndex(0, 1), CartesianIndex(0, -1))
                z = y + d
                checkbounds(Bool, σ, z) && σ[z] == c && !seen[z] && (seen[z] = true; push!(stack, z))
            end
        end
    end
    return n
end

op = layout(Tiling((8, 8); region = (17:24, 17:24), kinds = [:cell]), Fragile(; name = :f))
[npieces(ownership(solve(PottsProblem(Fragile(; name = :f, connected = c), op, (0, 100); seed = 1),
              SequentialCPM(); save_everystep = false).u[end]), 1) for c in (true, false)]
```

At this high temperature the unconstrained cell breaks into pieces; with
`connectivity(cell)` it stays whole. Connectivity is checked locally around each copy, so
it is cheap, and works on the GPU.
