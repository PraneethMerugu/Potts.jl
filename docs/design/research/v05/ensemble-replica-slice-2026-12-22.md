# ReplicaSlice probe: strided batched `:wg` replicas on ROCm

Probe only. Main `2c6646b98` (#328), worktree `spike-ensemble-gpu` left clean. Same machine
and stack as `REPORT.md` (gfx1151, Julia 1.13.4, KA 0.10.9, AMDGPU 2.13.1). Run 2026-12-22
13:50–14:35 EST, with `wait_and_lock` and the probe-bench lock, cores 12-15/28-31, one
Julia thread, `julia-scoped.sh` (40G) under `timeout -s KILL`.

Code: `variants/batched_strided.jl` (prototype, all modes), `variants/rs_audit.jl` (argument
audit), `rs_prof.py` (kernel-trace analysis). Logs: `logs/R0_*`–`R5_*`, `logs/S1_*`–`S7_*`.
ISA dumps: `profiles/rsisa_*`. Kernel trace: `profiles/S3_prof`.

## Executive summary

1. **The strided layout removes the AoA penalty completely.** Every batched kernel keeps the
   solo kernel's one argument struct in kernarg. Replica r's device arrays are replica 1's
   pointers plus a byte offset, rebuilt in the kernel as device arrays of the *same type*.
   - No `alloca` copy of the struct, no 13 KB LDS, and scratch equal to solo's (0 B; Zajac
     416 B against solo's 408 B).
   - VGPRs equal solo's on all four cases. SGPR spills rise by 0 to 18 (they go to VGPR
     lanes, not scratch).
   - Atomics lower exactly as in solo (the same `atomicrmw`, `cmpxchg` and `global_atomic`
     counts). There are no throw exits (0 `s_trap`, 0 trap or exception calls).
2. **One kernel source can serve R = 1 with zero penalty, but only as a type-level
   specialization.**
   - The same kernel with a `NoSlice` marker (no offsets, key in kernarg) compiles to ISA
     identical to main's `fused_mcs_kernel!`: 0 differing instruction lines on GG72,
     compartments, Wortel and Zajac. Device time is 1.000× solo.
   - The runtime-generic strided specialization at R = 1 costs 0.996–1.025× solo device
     time. GG72 is worst at +2.2–2.5%; Zajac is 0.4% faster.
3. **Throughput.** Strided beats AoA at every R ≥ 40 and saturates much later, because the
   13 KB LDS per workgroup no longer limits residency.

   | case | best strided MCS/s [R] | vs AoA best | vs best CPU | vs best streams |
   |---|---|---|---|---|
   | GG72 | 797,515 [arena, 320] | 1.98× | 3.63× | 20.7× |
   | compartments | 144,545 [leaf, 640] | 1.43× | 1.95× | 13.3× |
   | Wortel, batched `SitePhase` | 267,116 [arena, 512] | 2.17× | 1.82× | 14.1× |
   | Wortel, phases per replica | 164,848 [leaf, 512] | 1.34× | 1.12× | 8.7× |
   | Zajac | 11,735 [160] | 1.16× | 0.51× | 4.3× |

   AoA best and the baselines come from `REPORT.md` and this run. Zajac's register use does
   not change (192 VGPRs, one workgroup per CU), so it still saturates by R = 40.
4. **Correctness holds.**
   - 16 replicas × 40 MCS are bitwise equal to solo runs on `gg_lambda0`, compartments, GG72
     and Wortel (batched `SitePhase`).
   - Zajac matches 12–13/16 bitwise, with the same accepted copies per MCS (441.1–441.3
     against 441.0). Solo repeats matched 4/4.
   - Heterogeneous T through `ps[r]`: 15/16 bitwise on GG72 and on Zajac.
   - 0 B per warm MCS, status 0 and correct volume recounts in every run.
5. **Batched phases extend with the same template.** A batched `SitePhase`/`CellPhase` is
   one launch over an (n, R) grid that applies the same `_rs` slice and `keys[r]`/`ps[r]`.
   It took about 15 lines and moved Wortel from 159,610 to 246,021 MCS/s at R = 160.
   `FieldPhase` needs more (§8).
6. **One open cost: per-replica parameters from global memory.** `ps[r]` brings back a small
   private copy of `p` (48–80 B), because the generated code indexes `p.J[k₁, k₂]` at run
   time.
   - At R = 1 it is free. At saturation it costs GG72 11% (R = 160) and 27% (R = 320),
     compartments 5–8%, and Wortel and Zajac about 0%.
   - Seed-only ensembles keep `p` in kernarg and pay nothing.

**Recommendation: GO, and single path GO in the form "one kernel source, two
specializations".** Generalize `fused_mcs_kernel!` with a slice marker type, a key source and
a parameter source. Solo runs then compile to today's code bit for bit, and ensembles use the
batched specialization. Do not route solo runs through the runtime-generic R = 1 kernel: it
is close but not free (up to 2.5%).

## 1. What the AoA kernel paid for, and why

The AoA kernel (`batched_wg.jl`) loaded each replica's whole converted struct (`onces[r]`,
456–760 B) from global memory. The IR shows why that cost scratch (`profiles/isa_graner_glazier_72_UkGvrM/gpu_bfused!_2.opt.ll:1368`):

```llvm
%193 = getelementptr inbounds nuw [2 x i32], ptr addrspace(5) %.sroa.261032.0..sroa_idx, i32 %192
```

This is `tuple.jl:33 getindex` in `block_attempt!` (`checkerboard.jl:199`) and `shift`
(`lattice.jl:483`): the proposal relation's offset tuple, indexed by the drawn neighbor. A
dynamic index into an SSA aggregate forces the aggregate into private memory. SROA cannot
split it, and AMDGPU promotes part of it to LDS (13,312 B per workgroup). In the solo kernel
the same tuple sits in the byref kernarg (`addrspace(4)`, readonly, noalias), so the dynamic
index reads kernarg directly. Loading through the constant address space did not help
(`REPORT.md` §4.4): Julia loads the aggregate as a value and stores it to the stack.

The same mechanism explains the second AoA alloca (`[12 x i32]`, GG72): `ps[r]`, with
`p.J` indexed by cell kinds. §6 covers it.

## 2. Audit: what is per replica, what is shared (`rs_audit.jl`, `logs/R0_audit.log`)

Device-array leaves of `cache.args.once`. "Written" means the contents changed over 20 warm
MCS. No leaf is shared between two integrators today.

| case | per-replica, written by the sweep | per-replica, state not written by the sweep | `ctx` arrays |
|---|---|---|---|
| GG72 | `st.ownership`, `st.cell.volume`, `cnt` | `cell.kind`, `cell.generation`, `status` | none |
| compartments | + `cell.cluster_volume`, `cell.cluster_surface` | + `cell.cluster` | none |
| Zajac | + `cell.anchor`, `m1`, `m2`, `pair_cell`, `pair_count`, `pair_sum` | `st.model.#pair_status`, `status` | none (`contact_pairs` is only a `Relation`) |
| Wortel | + `cell.surface`, `st.site.act` (the `SitePhase` writes `act`) | `status` | none |
| Merks2008 (not batched here) | + `st.site.c`, `c__next`, `kind__in` | `site.c__mask`, `status` | `ctx.mobility.frozen` (Bool, 202²), field runtime behind a host `Ref` |

Everything else in `once` is isbits and shared:

- `ctx.lattice`, the `Relation` offset tuples, and `AllMobile`;
- `f` (RGFs, 0 B), `law`, `layout`, `s`;
- `tk` and `sl` (`nothing` on these cases).

The per-replica set is `st` (every array of `CPMState`), `cnt`, `status`, `key` (8 B), and
`p` when it varies. On these four cases nothing in `ctx` needs slicing. Merks2008 would need
`frozen` sliced, together with its field runtime (§8).

## 3. Design tested

- **Slice.** `_rs(a::ROCDeviceArray{T,N,A}, r, m) = ROCDeviceArray{T,N,A}(a.dims, a.ptr + off, a.maxsize)`.
  - It is mapped over `CPMState` (positional constructor) and its NamedTuples with Base
    `map`, which is not hand-written tuple recursion.
  - The generated `delta_H`, `commit!`, atomics and `block_stay!` see the solo types. Only
    the pointer changes.
  - `ctx`, `layout`, `f`, `law` and `s` are read in place from kernarg, exactly as in solo.
- **Layouts**, both in one device buffer:
  - *leaf* (research doc §3.1): array i has an `(dims…, R)` region. `off = (r−1)·len·sizeof(T)`
    comes from the array's own length, so no extra argument is needed.
  - *arena*: replica-major records. `off = (r−1)·S` for every array, with S a round value.
- **Key** `keys[r]` (8 B global load). **Parameters**: the shared `p` round value (kernarg),
  or `ps[r]`.
- **`NoSlice`**: the same kernel with `_rs(x, r, ::NoSlice) = x` and the key from kernarg.
  It is the solo specialization.
- **Host side (probe only):** the integrators adopt the arena.
  - Each integrator's own `ROCArray` objects are re-pointed into it (data copied, `buf` and
    `offset` swapped, old buffers kept alive).
  - The three owners of converted arguments (checkerboard cache, lifecycle pipeline,
    convert pipeline) get `task = _never_current()`, so they reconvert.
  - Per-replica phases, the count folds and the finish checks therefore read the strided
    state.
  - Debug runs (`logs/R1_debug*.log`) confirmed that adoption with main's own `step!`, and
    the strided kernel at R = 1 and R = 4, are bitwise equal to solo.

I did not build a wrapper `ReplicaSlice <: AbstractArray` type. It would change every array
type the RGFs and Atomix see, and it would need `pointer` methods for `Atomix.IndexableRef`.
A slice of the native device-array type avoids both. The atomic counts in §4 show that the
lowering is unchanged.

## 4. ISA and IR (`logs/R2_isa.log`, `logs/S1_isa.log`, `profiles/rsisa_*`)

Kernels compiled in one process per case; R = 4 for the batched ones.

| case | kernel | VGPR | SGPR | SGPR spill | VGPR spill | scratch B | LDS B | `alloca` | ISA insts | scratch ops | atomicrmw / cmpxchg |
|---|---|---|---|---|---|---|---|---|---|---|---|
| GG72 | solo `fused_mcs_kernel!` | 57 | 69 | 0 | 0 | 0 | 0 | 0 | 843 | 0 | 3 / 0 |
| | AoA `bfused!` | 72 | 106 | 66 | 0 | 464 | 13,312 | 4 | 2,412 | 45 | 3 / 0 |
| | strided leaf | 57 | 71 | 0 | 0 | 0 | 0 | 0 | 901 | 0 | 3 / 0 |
| | strided arena | 57 | 71 | 0 | 0 | 0 | 0 | 0 | 870 | 0 | 3 / 0 |
| | strided leaf, `ps[r]` | 59 | 107 | 13 | 0 | 52 | 0 | 1 (`p`) | 1,892 | 20 | 3 / 0 |
| | `NoSlice` | 57 | 69 | 0 | 0 | 0 | 0 | 0 | identical to solo | 0 | 3 / 0 |
| compartments | solo | 95 | 107 | 46 | 0 | 0 | 0 | 0 | 4,378 | 0 | 7 / 0 |
| | AoA | 94 | 107 | 194 | 0 | 592 | 13,312 | 4 | 6,590 | 71 | 7 / 0 |
| | strided leaf | 95 | 107 | 60 | 0 | 0 | 0 | 0 | 4,501 | 0 | 7 / 0 |
| | strided arena | 95 | 107 | 64 | 0 | 0 | 0 | 0 | 4,466 | 0 | 7 / 0 |
| | strided leaf, `ps[r]` | 94 | 107 | 58 | 0 | 80 | 0 | 1 (`p`) | 4,343 | 45 | 7 / 0 |
| | `NoSlice` | 95 | 107 | 46 | 0 | 0 | 0 | 0 | identical to solo | 0 | 7 / 0 |
| Wortel | solo | 64 | 107 | 2 | 0 | 0 | 0 | 0 | 2,718 | 0 | 5 / 0 |
| | AoA | 107 | 107 | 219 | 0 | 672 | 13,312 | 4 | 6,728 | 76 | 5 / 0 |
| | strided leaf | 64 | 107 | 7 | 0 | 0 | 0 | 0 | 2,806 | 0 | 5 / 0 |
| | strided arena | 64 | 107 | 7 | 0 | 0 | 0 | 0 | 2,763 | 0 | 5 / 0 |
| | strided leaf, `ps[r]` | 87 | 107 | 55 | 0 | 48 | 0 | 1 (`p`) | 3,972 | 20 | 5 / 0 |
| | `NoSlice` | 64 | 107 | 2 | 0 | 0 | 0 | 0 | identical to solo | 0 | 5 / 0 |
| Zajac | solo | 192 | 107 | 89 | 89 | 408 | 0 | 1 (`[2 x i64]` tuple) | 11,374 | 123 | 29 / 10 |
| | AoA | 192 | 107 | 385 | 16 | 832 | 13,312 | 5 | 16,437 | 148 | 29 / 10 |
| | strided leaf | 192 | 107 | 105 | 91 | 416 | 0 | 1 (as solo) | 11,617 | 126 | 29 / 10 |
| | strided arena | 192 | 107 | 105 | 91 | 416 | 0 | 1 (as solo) | 11,484 | 126 | 29 / 10 |
| | strided leaf, `ps[r]` | 192 | 107 | 176 | 104 | 460 | 0 | 2 | 12,722 | 155 | 29 / 10 |
| | `NoSlice` | 192 | 107 | 89 | 89 | 408 | 0 | 1 (as solo) | identical to solo | 123 | 29 / 10 |

- Every kernel has 0 `s_trap`, 0 `@llvm.trap` and 0 exception calls. Global atomics count 3 /
  7 / 5 / 33 in every variant.
- **`NoSlice` against solo:** a diff of the instruction streams (comments stripped) gives
  0 differing lines out of 868 / 4,520 / 2,764 / 11,714.
- **`once` stays in kernarg.** The kernel signature is the same `byref` struct, and the
  `s_load` counts stay close to solo's (GG72 23 against 22; Zajac 65 against 72).
- The arena layout needs 1–3% fewer instructions than leaf (one offset instead of one
  per array). Device time is the same (§5).
- **Zajac does not gain residency.** The 192-VGPR solo kernel already spills (408 B scratch).
  Strided adds 8 B and 2 VGPR spills; it does not reduce register use.

## 5. R = 1 parity (single-path question)

Device time per MCS from the rocprofv3 kernel trace (`profiles/S3_prof`, median of the last
150 of 200 dispatches; `rs_prof.py`). Wall time is from `logs/S2_bench_r1.log` (400 MCS,
best of 3, interleaved).

| case | solo µs | AoA | strided leaf | strided arena | strided `ps[r]` | `NoSlice` | wall: leaf / arena / `NoSlice` |
|---|---|---|---|---|---|---|---|
| GG72 | 201.3 | 1.011 | 1.022 | 1.025 | 1.000 | **1.000** | 1.029 / 1.027 / 1.000 |
| compartments | 704.1 | 1.509 | 1.008 | 1.011 | 0.984 | **1.000** | 1.012 / 1.013 / 1.004 |
| Wortel | 368.8 | 1.200 | 1.003 | 1.007 | 0.968 | **0.997** | 1.004 / 1.007 / 0.998 |
| Zajac | 2,848.5 | 1.159 | 0.996 | 0.996 | 0.997 | **1.000** | 0.996 / 0.997 / 1.000 |

The values are ratios to solo; the p10–p90 spread is about ±2% of the median.

- `NoSlice` is solo, by construction and by measurement.
- The runtime-generic strided kernel at R = 1 is within about 2.5%. The cost is the offset
  arithmetic and the `keys[r]` load in a kernel with no headroom (GG72's solo kernel is
  843 instructions).
- **Not explained:** the `ps[r]` variant at R = 1 is as fast as or faster than solo on three
  cases (Wortel 0.968), even though it has scratch. One hypothesis is less SGPR pressure
  once `p` is in memory. I did not test it.

## 6. Throughput (`logs/R3_*`, `logs/S4_*`, `logs/S6_*`, `logs/S7_*`)

Aggregate MCS/s. Within each R block, every variant was timed in 3 interleaved rounds (best
of 3; 200 MCS per round), with a solo drift control (solo varied by ≤ 1% inside a run and ≤ 5% across runs).

| case | R | AoA | strided leaf | strided arena | strided leaf `ps[r]` | arena + batched `SitePhase` |
|---|---|---|---|---|---|---|
| GG72 | 40 | 174,036 | 179,195 | 180,106 | 175,511 | – |
| | 160 | 388,648 | 540,645 | 542,665 | 483,252 | – |
| | 320 | 395,939 | 796,120 | **797,515** | 584,128 | – |
| | 640 | 402,814 | 780,966 | 781,382 | 594,128 | – |
| compartments | 40 | 33,381 | 48,074 | 48,163 | 48,369 | – |
| | 160 | 95,349 | 139,434 | 138,646 | 132,235 | – |
| | 320 | 101,071 | 143,386 | 142,600 | 133,611 | – |
| | 640 | 97,668 | **144,545** | 142,925 | 133,268 | – |
| Wortel | 40 | 58,917 | 72,905 | 72,127 | 73,731 | 85,841 |
| | 160 | 99,768 | 159,610 | 158,991 | 161,339 | 246,021 |
| | 256 | 119,016 | 153,282 | 152,615 | 150,518 | 229,757 |
| | 512 | 123,044 | 164,848 | 163,619 | 162,561 | **267,116** |
| Zajac | 40 | 9,953 | 11,639 | 11,626 | 11,613 | – |
| | 160 | 10,125 | 11,720 | 11,727 | **11,735** | – |

- **Device time per batch MCS at R = 160** (kernel trace): GG72 291 µs strided against
  399 µs AoA; compartments 1,148 against 1,652; Wortel sweep 611 against 1,223; Zajac
  13,610 against 15,831.
- **ns per site·MCS at best:** GG72 0.242, compartments 0.692, Wortel 0.374 with batched
  `SitePhase`, Zajac 3.79. The best CPU result is 0.88 / 1.35 / 0.68 / 1.92.
- **Wortel R = 256 against 160.** R = 256 is slower than R = 160 in every variant. R = 512
  recovers, which suggests a wave-quantization effect at 256 × 160 work items on 40 CUs. I
  did not profile it.
- **Memory:** free device memory stayed at about 63 GiB. Per-replica state is 22 KB (GG72)
  to 100 KB (Zajac).

## 7. Correctness (`logs/R4_equiv.log`, `logs/R5_hetero.log`, `logs/S5_equiv_wsite.log`)

16 replicas × 40 MCS against solo `init` + `step!` for replica r:

| case | layout | bitwise = solo | solo repeat | accepted/MCS batched / solo | status, volumes, warm alloc |
|---|---|---|---|---|---|
| `gg_lambda0` | leaf, arena | 16/16, 16/16 | 4/4 | 359.7 ± 8.9 / 359.7 ± 8.9 | ok, ok, 0 B |
| compartments | leaf, arena | 16/16, 16/16 | 4/4 | 690.8 ± 9.6 / 690.8 ± 9.6 | ok, ok, 0 B |
| GG72 | leaf, arena | 16/16, 16/16 | 4/4 | 298.0 ± 4.2 / 298.0 ± 4.2 | ok, ok, 0 B |
| Zajac | leaf / arena | 12/16 / 13/16 | 4/4 | 441.1 ± 3.4, 441.3 ± 3.3 / 441.0 ± 3.8 | ok, ok, 0 B |
| Wortel | arena + batched `SitePhase` | 16/16 | 4/4 | 19.9 ± 1.7 / 19.9 ± 1.7 | ok, ok, 0 B |
| GG72, T_r = T(0.5 + r/16) via `ps[r]` | leaf | 15/16 | – | 193 → 389 rising; solo 193 → 387 | ok, ok, 0 B |
| Zajac, same | leaf | 15/16 | – | 250 → 589; one replica 523 against 524 | ok, ok, 0 B |

The non-bitwise replicas are in volume- and pair-coupled models, where races between work
items decide outcomes (the D-271/D-370 contract). AoA showed the same thing (GG72 15/16,
Zajac 11/16).

## 8. Extension to phases (`Exec.launch!`)

- **`SitePhase` / `CellPhase` (tested).** They call `Exec.launch!(backend, body, n, (f!, st,
  p, ctx, key, mcs))`.
  - The batched form is one KA kernel over `ndrange = (n, R)`. Work item (j, r) calls
    `body(j, f!, _rs(st, r, m), _rp(ps, p, r), ctx, _rk(keys, key, r), mcs)`.
  - Same types, same generated phase function, no Atomix change. Wortel 16/16 bitwise,
    0 B per step.
  - In LatticeFields this belongs as a batched `Exec.launch!` variant. Its argument tuple
    would carry per-replica markers, for example a `PerReplica(vector)` for `key`/`p`, and
    `_rs` for arrays.
  - D-046 stays clean: the markers are layout types, not model content.
- **`FieldPhase` (assessed, not tested).**
  - The plans are already shared by every trajectory (`fields.jl:121`).
  - The per-replica parts are the field arrays in `st.site` (sliced already), the runtime
    behind `ctx.__fieldsK` (a host `Ref` holding clamps, copies and a status word), and
    `ctx.mobility.frozen`.
  - *Explicit* substeps are site-parallel launches through `LatticeFields.Launch`, and the
    (n, R) template applies once the runtime arrays live in the arena.
  - *Implicit* solvers reduce over the lattice in workgroup trees (`Schedule.workgroups!`,
    LDS). Batching them needs one reduction slot per replica and an R-aware schedule. That
    is real LatticeFields work, not a slice.
  - `ctx` would need the same `_rs` over its per-replica arrays. A type-level tag of which
    `ctx` arrays are per replica avoids slicing shared ones by mistake.
- **Lifecycle: not exercised.** `LifecyclePhase` ran per replica on arena-backed arrays
  without error, but none of these cases has lifecycle events. Batching the planner and the
  event rounds is a separate item.

## 9. Code rules, D-046 and the single path

- **D-046.** The new types are layout markers (`LeafStride`, `Arena`, `NoSlice`) and device
  arrays of isbits `RNGKey` and `PottsParameters`. No type encodes model content.
- **INTERNALS §5.**
  - `_rs` and `_roff` are leaf primitives (`@inline` allowed).
  - The two `@inbounds` reads (`keys[r]`, `ps[r]`) have an adjacent bounds proof: r ≤ R
    from `ndrange = G·R`.
  - No `@generated` and no throw. The kernels contain no `Float64`.
  - The slice uses Base `map` over NamedTuples.
- **Single KA path.** One kernel definition, specialized by the slice marker, key source and
  parameter source, is one source path in the D-406 sense: the fused and per-phase kernels
  are already separate specializations of one sweep.
  - The solo specialization is today's kernel, bit for bit (§4, §5).
  - The batched specialization adds a uniform slice.
  - This needs a ruling that amends D-273 and extends D-406. It does not need a second
    sweep primitive.
- **Host side for a real design.** The probe's adoption hack (swapping `ROCArray.buf`) is not
  a design. A real build allocates per-replica state in the arena at `init` and builds R
  integrator views or one batched integrator. It also needs per-replica status, stop,
  output and checkpoint rules (research doc §5).

## 10. Verdicts

| item | verdict | evidence |
|---|---|---|
| Strided slice (leaf or arena) removes the AoA penalty | **Confirmed** | §4: no copy, scratch = solo, LDS 0, atomics unchanged |
| R = 1 on the runtime-generic batched kernel at zero penalty | **No, near** (0.996–1.025) | §5 |
| R = 1 on a `NoSlice` specialization of the same kernel | **Yes, identical ISA** | §4, §5 |
| Batched `:wg` ensembles (strided) | **GO** for a design and gated build | §6: 1.8–3.6× best CPU on GG72, compartments and Wortel with batched sites |
| Batched `SitePhase`/`CellPhase` via the same template | **GO** | §8, Wortel +54% at R = 160 |
| `FieldPhase` (explicit) | Likely; needs the arena for the field runtime | §8 |
| `FieldPhase` (implicit), lifecycle | Not assessed in depth | §8 |
| Leaf against arena layout | No measurable difference; choose by host-side I/O | §4, §6 |
| Heterogeneous `ps[r]` | Works, but costs 0–27% at saturation (`p` private copy) | §4, §6 |

## 11. Open issues and next steps

1. **The cost of per-replica `p` at saturation** (GG72 −27% at R = 320). Options, all
   untested:
   - pass `p` through kernarg when every replica shares it (already free);
   - a parameter wrapper that reads the dynamically indexed fields from memory (changes the
     type the RGFs see);
   - AMDGPU promote-alloca limits.
2. **Wortel R = 256 dip** (§6): profile occupancy and wave counts.
3. **Zajac stays below the CPU** (0.51×). Its 192 VGPRs and 408 B solo scratch are a solo
   kernel issue (kernel-shrink work), not an ensemble issue.
4. **Not covered by this probe:**
   - lifecycle with events;
   - `FieldPhase` batching;
   - `ctx` arrays (Merks2008 `frozen`);
   - a design for per-replica stop and output;
   - a wrapper `AbstractArray` slice and its Atomix lowering.
5. **Measurement caveat.** Other builder Julia processes were running on other cores during
   some runs (the logs record busy processes). The interleaved rounds and solo drift
   controls (≤ 1% inside a run, ≤ 5% across runs) bound the effect, and the kernel-trace device times agree with
   wall time.
