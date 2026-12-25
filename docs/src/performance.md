# [Performance](@id performance)

Which algorithm and which hardware should you use? In short:

| You have | Use |
|:---|:---|
| one run on a small lattice | `SequentialCPM()` on the CPU |
| one run, mostly medium or cell interior | `SequentialCPM(; skip_interior = true)` |
| one run on a large lattice | `CheckerboardCPM()` on a [GPU](@ref tutorial-gpu) |
| many replicates of a small model | an [ensemble](@ref performance-ensembles) on a GPU or on all CPU threads |

The timings on this page are from one computer, an AMD Ryzen AI Max+ 395 with its integrated Radeon
8060S GPU and Julia 1.13.4. Time your own model before you choose.

## One run

Time per Monte Carlo step (MCS), after compilation:

| Model | Lattice | `SequentialCPM`, one CPU thread | `CheckerboardCPM`, GPU |
|:---|:---|---:|---:|
| cell sorting (`GranerGlazier`) | 72 × 72 | **0.088 ms** | 0.21 ms |
| cell sorting | 288 × 288 | 1.4 ms | **0.37 ms** |
| cell sorting | 1152 × 1152 | 28 ms | **0.60 ms** |
| vasculogenesis, one field (`MerksVasculogenesis`) | 100 × 100 | 1.1 ms | **0.64 ms** |
| vasculogenesis, one field (`Merks2008`) | 202 × 202 | 4.4 ms | **0.51 ms** |
| nucleus migration, one field (`FortunaMigration`) | 80 × 80 × 21 | 4.3 ms | **1.2 ms** |

The GPU time grows little with the lattice, so a large lattice gains the most: at
1152 × 1152, the GPU is about 46 times as fast as one CPU thread. A field also moves the balance to the
GPU, because its solver runs there too. The two algorithms do not make the same trajectory ([what differs](@ref manual-algorithms-checkerboard)).

These are medians of five runs on 25 December 2026, without saving. The CPU used `Float64` and the GPU
`Float32`. Other programs were running on the computer, so expect some spread. The slowest CPU run was
36 % above its median. On the GPU, four runs agreed within 10 %, and the fifth was up to 70 % slower on
the two smaller sorting lattices.

## [The first run of a session](@id performance-session)

Julia compiles code the first time it runs it. In a new session, [Getting started](@ref
getting-started) took:

| Step | Time |
|:---|:---|
| load the packages | 10 s |
| the first model, from its definition to its solution | 48 s |
| another model in the same session | 1 to 2 s |
| a new problem of the same model, a `remake` or a new `solve` | less than 0.3 s |

These times are from 24 December 2026, with one thread. So keep one session open while you work.
Changes with `remake` reuse the compiled code ([what it can change](@ref scans-remake)).

`Pkg.add` compiles the packages themselves, for several minutes. That happens once, and again after an
update.

## [Ensembles](@id performance-ensembles)

**On the CPU, use `SequentialCPM` on all threads.** Start Julia with `julia --threads=auto`. On most
models, an ensemble ran 13 to 15 times as fast on 16 threads as on one. The second hardware thread of
each core added another 15 to 29 %. The exception was `Merks2008`, whose field loops already use several
threads in one run: it reached 9 times on 16 threads and lost 6 % on 32. In an ensemble,
`CheckerboardCPM` was 1.4 to 1.9 times slower per site than `SequentialCPM`.

**On an AMD GPU, small models run as one batch.** This table gives the MCS per second of all replicates
together, for three ways to run them:

- **GPU batch**: 160 replicates in one batch (`EnsembleBatched()`);
- **GPU side by side**: the same replicates with `EnsembleThreads()`, 16 Julia threads and
  `GPU_MAX_HW_QUEUES=8`;
- **CPU**: 32 replicates of `SequentialCPM` on 32 threads.

| Model | Lattice | GPU batch | GPU side by side | CPU |
|:---|:---|---:|---:|---:|
| Graner–Glazier cell sorting | 72 × 72 | **534,000** | 42,300 | 220,000 |
| compartment cells | 100 × 100 | **137,000** | 12,400 | 74,200 |
| Act cell (`WortelAct`) | 100 × 100 | **234,000** | 20,100 | 147,000 |
| elongated cells with `interfaces` | 150 × 150 | 11,600 | 3,400 | **23,200** |

The batch was the fastest for three of these models, and the CPU for the last one. So time both.

Models with fields or lifecycle rules run side by side by default. There, `GPU_MAX_HW_QUEUES=8` matters:
with 64 replicates side by side, it raised the total by 8 to 58 % over the default of 4 queues, in five
cases. The [GPU guide](@ref tutorial-gpu) shows how to set it.

These are quick timings of 22 and 23 December 2026. Each is the fastest of two or three repeats.

## [Skipping the interior](@id performance-skip-interior)

`SequentialCPM(; skip_interior = true)` gives the same statistics as `SequentialCPM()` in less time
when few sites lie on a cell boundary ([how](@ref manual-algorithms)):

| Run | Speed-up |
|:---|:---|
| 169 cells that cover 5 % of a 400 × 400 lattice | 4.4 |
| a colony that grows from one cell to 10⁴ cells on a 1400 × 1400 lattice | 2.8 (178 s instead of 504 s) |

These timings are from 8 October 2026, on one CPU thread.

## Make a run faster

- **Save less.** Each saved state costs memory and, on a GPU, a transfer to the host. Set `saveat`, or
  `save_everystep = false` to keep only the ends.
- **Keep only what you need.** In an ensemble, `output_func` reduces each run as it ends.
- **Use `Float32` on a GPU.** Build the problem with `T = Float32`.
- **Reuse the compiled model.** Scan parameters with `remake`, not with new models.
