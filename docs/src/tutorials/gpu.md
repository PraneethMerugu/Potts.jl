# [Tutorial 8: running on a GPU](@id tutorial-gpu)

The same model runs on a GPU without changes. You build the problem in single precision.
You then solve it with the parallel `CheckerboardCPM` algorithm on a GPU backend. You will
learn:

- what `CheckerboardCPM` does and how it differs from `SequentialCPM`;
- how to build a problem for a GPU with `T = Float32`;
- the two lines that move a run to the GPU.

!!! warning "This page runs on the CPU"
    The documentation is built on a machine without a GPU. Every block on this page runs on
    the CPU, except the two blocks marked **GPU only**. These two blocks show the lines to
    add.

GPU runs use a [KernelAbstractions](https://github.com/JuliaGPU/KernelAbstractions.jl)
backend. ROCm (AMD GPUs, through [AMDGPU.jl](https://github.com/JuliaGPU/AMDGPU.jl)) is tested
in CI. Metal (Apple GPUs, through [Metal.jl](https://github.com/JuliaGPU/Metal.jl)) is
supported but not tested in CI.

## The checkerboard algorithm

`CheckerboardCPM` makes copy attempts in parallel. `SequentialCPM` makes one copy attempt
after another, which cannot be parallelized. `CheckerboardCPM` cuts the lattice into blocks
and makes copy attempts in all blocks at once, at sites far enough apart not to interact. It
samples the same model with kinetics close to `SequentialCPM`'s (see
[Kinetics](@ref manual-algorithms-checkerboard-time)).

- Use one algorithm throughout a study.
- On a GPU, or on the CPU with more than one Julia thread, the same seed does not give the
  same run: the outcome depends on the timing of the parallel work. On one thread it does.

`CheckerboardCPM` runs on the CPU too:

```@example gpu
using PottsDynamics, PottsModels, CairoMakie
CairoMakie.activate!(type = "png") # hide

σ0, kinds0 = graner_glazier_state(2)                  # the paper's aggregate, 2×2 tiles
@named gg = GranerGlazier(; lattice = size(σ0))
prob = PottsProblem(gg, [ownership => σ0, kind => kinds0], (0, 1600); seed = 1, T = Float32)
sol = solve(prob, CheckerboardCPM(); saveat = 25)
fig, ax, plt = pottsplot(sol; index = 1, figure = (; size = (420, 420)))
record(fig, "gpu_checkerboard.mp4", eachindex(sol.t); framerate = 12) do i
    plt.index = i
end
nothing # hide
```

```@raw html
<video src="../gpu_checkerboard.mp4" controls autoplay loop muted playsinline width="420"></video>
```

This is the shipped Graner & Glazier model with the paper's parameters, on four tiles of
the paper's aggregate.

| | Paper | Here |
|---|---|---|
| Cells | one aggregate of about 1000 cells | 4 × 64 cells |
| Copy attempts | sequential | checkerboard |
| Run length | up to 10⁴ of its MCS (Monte Carlo steps) | 100 of its MCS |

`T = Float32` builds the generated code and the state in single precision. GPUs need it.
Apple GPUs have no double precision at all. Other GPUs are much faster in single precision.
`remake` converts the parameters you give it to the problem's type.

## Moving to the GPU

1. Load the GPU package. Load it after PottsDynamics and PottsModels, as on this page. On AMD
   GPUs, PottsDynamics caches its compiled code for this order, so the first problem compiles less.
2. Pass its backend to `solve`.

**GPU only** (not run when the documentation is built):

```julia
using Metal
sol = solve(prob, CheckerboardCPM(); backend = MetalBackend(), saveat = 25)
```

Everything else is unchanged. The state lives on the GPU during the run. PottsDynamics.jl
transfers every saved state back to the host, so `sol.u`, `sol[:volume]`, `pottsplot`
and the rest work as on the CPU. Ensembles take the backend too:

**GPU only**:

```julia
solve(EnsembleProblem(prob), CheckerboardCPM(); backend = MetalBackend(), trajectories = 64, saveat = 100)
```

On an AMD GPU (ROCm), an ensemble of a `CheckerboardCPM` problem can run as one batch
(`EnsembleBatched`): each MCS of all its trajectories is one kernel launch, with one
workgroup per trajectory, and each site, cell, model, copy and history phase is one launch
for all of them. One run of a small lattice leaves most of the GPU idle; a batch fills it
with the workgroups of the other trajectories. Each trajectory keeps its own random
stream. A batch holds at most 512 trajectories (fewer when they do not fit in half of
the free GPU memory); more trajectories run as consecutive batches.

Without an ensemble algorithm, `solve` batches only when the whole MCS of the model
batches: a lattice whose blocks fit in one workgroup (at most 640 blocks), no `callback`,
trajectories of one size (a `prob_func` may change the seed and the parameter values, not
the capacity), and only sweeps and site, cell, model, copy and history phases (no field
phase, no lifecycle, no `HostPhase`). Every other ensemble, and every ensemble on another
GPU, runs with `EnsembleThreads()`: several runs at once, each on its own GPU queue. A
run that waits for the GPU yields its CPU thread. So the `MetalBackend()` call above runs
`EnsembleThreads()`.

Pass an ensemble algorithm to choose. `EnsembleBatched()` also batches a model with other
phases (they run once per trajectory, which can be slower than `EnsembleThreads()`), and on
Metal (written, but not yet tested on a Mac). It throws an error that names the reason
when the ensemble cannot batch. `EnsembleThreads()` always runs trajectories side by side,
and `EnsembleSerial()` runs them one after another.

With `EnsembleThreads()` on AMD GPUs, HIP puts all GPU queues of a process on 4 hardware
queues by default. Export `GPU_MAX_HW_QUEUES=8` (or `16`) before Julia loads AMDGPU, for
example `GPU_MAX_HW_QUEUES=8 julia -t 16`. Set from Julia after `using AMDGPU`, it has no
effect. On an AMD Radeon 8060S, about 8 queues run at once. There, 64 trajectories of a
72² Graner–Glazier model under `EnsembleThreads()` on 16 Julia threads gave 6.0 times the
MCS per second of one run with the default. With `GPU_MAX_HW_QUEUES=8` they gave 8.5
times. Other GPUs are not measured.

On the CPU, use the same calls without `backend`, as above:

```@example gpu
ens = solve(EnsembleProblem(prob; output_func = (s, i) -> (total_energy(prob, s.u[end]), false)),
    CheckerboardCPM(); trajectories = 2, save_everystep = false)
ens.u
```

## Tips for fast GPU runs

- **Save sparingly.** Each saved state is a transfer from the GPU to the host. Save only
  the times you need (`saveat`). In an ensemble, you can instead reduce on the fly with an
  `output_func`.
- **Big lattices pay off.** A GPU is fast when there are many blocks to run at once. Small
  lattices are often faster on the CPU.
- **Run ensembles for many seeds.** Many runs at once fill the GPU better than one run
  alone (see above). On AMD GPUs, export `GPU_MAX_HW_QUEUES=8` before Julia loads AMDGPU
  for ensembles that run with `EnsembleThreads()`.
- **Use the same model.** Everything a model can express runs on the GPU: fields, cell and
  model ODEs with fixed-step solvers, divisions, links and components. An `Adaptive` ODE
  solver integrates on the host and transfers the state once per MCS.
- **Random numbers.** PottsDynamics.jl draws the random numbers from counter-based streams keyed by
  the seed, so the draws do not depend on thread scheduling. The outcome of a
  `CheckerboardCPM` run still does, because its copies read cell totals as they change.

## What you learned

- `CheckerboardCPM` is the parallel algorithm. It runs on the CPU and on GPUs.
- `PottsProblem(…; T = Float32)` builds a single-precision problem.
- `solve(prob, CheckerboardCPM(); backend = MetalBackend(), save_everystep = false)` runs it on an Apple GPU.

The full run of the sorting model, as long as in the paper:

```@example gpu
Main.paper_run("graner_glazier", "../../") # hide
```

You have finished the tutorials. The [Workshop](@ref workshop) has exercises to practice
with, and the [Manual](@ref manual-models) describes every part of the model language.
