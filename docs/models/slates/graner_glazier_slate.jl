import KaimonSlate; KaimonSlate.standalone!(@__MODULE__; dir = @__DIR__)

#%% md id=title title
@md"""
# Cell sorting by differential adhesion
### Graner and Glazier (1992), interactive and experimental
"""

#%% md id=about
@md raw"""
Mix two kinds of cells, dark and light. Whether they sort depends on the energy of a
dark–light contact, $J(d, l)$. Move the slider to change it.

**The papers' sorting regime is $8 < J(d, l) < 14$.** Their value is 11. The hierarchy is

$$J(d,d) < \tfrac{1}{2}\big(J(d,d) + J(l,l)\big) < J(d,l) < J(l,l) < J(d,M) = J(l,M),$$

with $J(d,d) = 2$, $J(l,l) = 14$ and $J(d,M) = J(l,M) = 16$. Below 8 the kinds mix. Above
14 the papers' hierarchy does not hold.

Each value is **one run with one seed**: 64 cells, for 800 MCS (50 MCS of the papers). It
illustrates the mechanism and is not a result. The comparison with the papers, with
replicates, is on the model page:
<https://praneethmerugu.github.io/PottsDynamics.jl/dev/published/09_cell_sorting/>.

The notebook runs in a project with PottsDynamics, PottsModels and KaimonSlate.
"""

#%% code id=setup
using PottsDynamics, PottsModels

#%% md id=model_text
@md"""
The model is `GranerGlazier` of PottsModels, on its default 72 × 72 lattice. `remake`
changes `J` without compiling again.
"""

#%% code id=problem
@named sorting = GranerGlazier()
σ₀, kinds₀ = graner_glazier_state()
prob = PottsProblem(sorting, [ownership => σ₀, kind => kinds₀], (0, 800); seed = 1);

#%% code id=helpers
function run_sorting(J_dl)
    J = [0 16 16; 16 2 J_dl; 16 J_dl 14]
    return solve(remake(prob; p = [:J => J]), SequentialCPM(); saveat = 0:80:800)
end

# the kind of the cell at every site: 0 medium, 1 dark, 2 light
function kind_map(u)
    σ, k = ownership(u), cell_kinds(u)
    return [s == 0 ? 0 : Int(k[s]) for s in σ]
end

# the dark–light share of the boundary length, as in the papers: every pair of unlike
# neighbors counts once, also those with the medium
function heterotypic_share(u)
    σ, k = ownership(u), cell_kinds(u)
    nx, ny = size(σ)
    unlike = total = 0
    for y in 1:ny, x in 1:nx, (dx, dy) in ((1, 0), (0, 1), (1, 1), (1, -1))
        a, b = σ[x, y], σ[mod1(x + dx, nx), mod1(y + dy, ny)]
        a == b && continue
        total += 1
        unlike += a != 0 && b != 0 && k[a] != k[b]
    end
    return unlike / total
end

regime(J_dl) = 8 < J_dl < 14 ? "inside" : "outside";

#%% code id=runs
runs = Dict(J_dl => run_sorting(J_dl) for J_dl in 2:1:16);

#%% code id=controls
@bind J_dl Slider(2:1:16; default = 11, label = "J(dark, light); sorting regime: 9 to 13")

#%% code id=final_state hidecode
echart(
    :heatmap, 1:72, 1:72, @replay(J_dl, kind_map(runs[J_dl].u[end]));
    title = "After 800 MCS: 0 medium, 1 dark, 2 light"
)

#%% code id=curve hidecode
echart(
    :line, collect(0:80:800), @replay(J_dl, heterotypic_share.(runs[J_dl].u));
    title = "Dark–light share of the boundary, one run"
)

#%% md id=reading
@md"""
With J(dark, light) = {{ J_dl }}, **{{ regime(J_dl) }}** the papers' sorting regime, the
dark–light share ends at {{ round(heterotypic_share(runs[J_dl].u[end]); digits = 3) }} in
this one run.
"""

# ╔═╡ Slate.config · per-notebook settings (Settings panel)
#   format = 2
# ╚═╡
