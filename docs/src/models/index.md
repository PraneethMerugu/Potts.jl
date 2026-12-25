# [Model gallery](@id models)

Seven models from the literature, ready to run. Each page shows what the model is about, runs
it in a few lines, gives the complete `@potts_model` next to the equations, and says if and
how the results were compared with the paper.

```@raw html
<div style="display:grid;grid-template-columns:repeat(auto-fill,minmax(290px,1fr));gap:1.5rem;margin-bottom:1.5rem;">
```

```@raw html
<div>
<video src="../assets/paper_runs/graner_glazier.mp4#t=5" controls loop muted playsinline preload="metadata" style="width:100%;height:210px;object-fit:contain;"></video>
```
**[Cell sorting](@ref model-graner-glazier)** (Graner & Glazier 1992)

Mixed embryonic cells sort by adhesion alone: one kind forms a core, the other wraps around it.

```julia
@named m = GranerGlazier()
```

Checked against the paper: partly, two results differ. [Script](scripts/graner_glazier.jl)
```@raw html
</div>
```

```@raw html
<div>
<video src="../assets/paper_runs/merks_vasculogenesis.mp4#t=5" controls loop muted playsinline preload="metadata" style="width:100%;height:210px;object-fit:contain;"></video>
```
**[Blood vessel networks](@ref model-merks)** (Merks et al. 2006, 2008)

Endothelial cells follow their own chemical signal and join into a network, if they are long or stop at contact.

```julia
@named m = Merks2006()
```

Checked against the paper: yes, with open points. [Script](scripts/merks.jl)
```@raw html
</div>
```

```@raw html
<div>
<video src="../assets/paper_runs/akeeb_invasion.mp4#t=5" controls loop muted playsinline preload="metadata" style="width:100%;height:210px;object-fit:contain;"></video>
```
**[Tumor invasion](@ref model-akeeb)** (Akeeb, Marcus & Jiang 2026)

A few leader cells pull a tumor into the tissue around it, as fingers, clusters or single cells.

```julia
@named m = AkeebInvasion()
```

Checked against the paper: yes, with one deviation. [Script](scripts/akeeb.jl)
```@raw html
</div>
```

```@raw html
<div>
<video src="../assets/paper_runs/wortel_act.mp4#t=5" controls loop muted playsinline preload="metadata" style="width:100%;height:210px;object-fit:contain;"></video>
```
**[Cell crawling](@ref model-wortel-act)** (Niculescu et al. 2015; Wortel et al. 2021)

A cell that remembers where it has just moved polarizes and crawls.

```julia
@named m = WortelAct()
```

Checked against the paper: no comparison on the page. [Script](scripts/wortel_act.jl)
```@raw html
</div>
```

```@raw html
<div>
<video src="../assets/paper_runs/openvt_monolayer.mp4#t=5" controls loop muted playsinline preload="metadata" style="width:100%;height:210px;object-fit:contain;"></video>
```
**[Growing monolayer](@ref model-openvt)** (OpenVT benchmark)

One cell grows and divides into a colony, and crowded cells can stop growing.

```julia
@named m = OpenVTReferenceMonolayer()
```

Checked against the paper: no comparison on the page. [Script](scripts/openvt.jl)
```@raw html
</div>
```

```@raw html
<div>
<video controls loop muted playsinline preload="metadata" style="width:100%;height:210px;object-fit:contain;"><source src="foam/boundary_shear.mp4#t=5" type="video/mp4"><source src="../published/04_foam_boundary_ordered.mp4#t=5" type="video/mp4"></video>
```
**[Foam under shear](@ref model-foam)** (Jiang et al. 1999)

Pushed bubbles first resist like a solid, then slide past each other like a liquid.

```julia
@named m = ShearedFoam()
```

Checked against the paper: provisional, most checks fail. [Script](scripts/foam.jl)
```@raw html
</div>
```

```@raw html
<div>
<video src="fortuna/crawling.mp4#t=5" controls loop muted playsinline preload="metadata" style="width:100%;height:210px;object-fit:contain;"></video>
```
**[Crawling cell in 3D](@ref model-fortuna)** (Fortuna et al. 2020)

A thin sheet of actin at the substrate pulls a cell and its nucleus along.

```julia
@named m = FortunaMigration()
```

Checked against the paper: not yet. [Script](scripts/fortuna.jl)
```@raw html
</div>
```

```@raw html
</div>
```

The videos of the first five models are runs at the paper's size. Those of the foam and the
3D cell are the short runs of their pages.

## Start from a model

Load the packages, build a model with its constructor, and give it a start:

```julia
using PottsDynamics, PottsModels, CairoMakie

@named sorting = GranerGlazier()
σ, kinds = graner_glazier_state()
prob = PottsProblem(sorting, [ownership => σ, kind => kinds], (0, 1600); seed = 1)
sol = solve(prob, SequentialCPM(); saveat = 0:100:1600)
pottsplot(sol; index = length(sol.t))
```

The first model of a session takes about a minute to compile. After that, most runs on these
pages take 1 to 3 s on one CPU thread (AMD Ryzen AI Max+ 395). The 3D cell takes about 30 s
per run.

Keywords change the lattice and the parameters: `GranerGlazier(; T = 5.0)`. Each page has
the starting state and the solver settings of its model.

## Take a page with you

Every *Script* link above is a page as one plain Julia file. Run it with
`julia --project=. graner_glazier.jl`, in a project that has the packages
([Installation](../index.md#Installation)). To open it as a notebook, install
[KaimonSlate](https://github.com/kahliburke/KaimonSlate.jl) once with
`pkg> app add KaimonSlate`, and run `slate graner_glazier.jl` in a terminal.

There is also one interactive notebook with sliders, as an experiment:
[`graner_glazier_slate.jl`](scripts/graner_glazier_slate.jl) for cell sorting. It needs
KaimonSlate.

## How the models are checked

*Checked against the paper* sums up a comparison whose targets and tolerances are written
down in the repository. [Paper models: status](@ref paper-status) has the counts, the
records and every open deviation.
