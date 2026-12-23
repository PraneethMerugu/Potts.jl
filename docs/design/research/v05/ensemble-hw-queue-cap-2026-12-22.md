# PR #329 tie-breaker: `GPU_MAX_HW_QUEUES` and the 8-trajectory cap

Probe only. Main `2c6646b98` (worktree `spike-ensemble-gpu` clean). PR #329's cap code
(`perf/ensemble-hwq-cap-docs`: `_device_stream_tasks`, `solve_batch` for
`EnsembleThreads`, `_stream_map`) was copied into `/tmp/ensemble-probe/hwq_cap.jl` and
evaluated into CorePotts at run time, with `DEVICE_MAX_STREAMS` replaced by a switch. So one
process compares:

- **uncapped**: SciMLBase's own threaded batch, 16 tasks (main today);
- **capped8**: the PR's 8-task map.

Run 2026-12-22 15:34–16:07 EST:

- one fresh `julia-scoped.sh` process per `GPU_MAX_HW_QUEUES` value, set in the
  environment before Julia starts;
- `taskset -c 0-15`, `julia -t 16`, the same for every row;
- `wait_and_lock exclusive`, `/tmp/potts-probe-bench.lock`, `timeout -s KILL`;
- `lane-status.sh` before: `ci_busy=false`, no active pueue task (#135 stashed).

**Method** (as `s1_ens.jl`): the warm single-trajectory time t₁ sets N2 = 0.8 s / t₁ and
N1 = N2/4. The aggregate is MCS/s = R / ((w(N2) − w(N1)) / (N2 − N1)). There were 3 reps,
with capped and uncapped interleaved within each rep, and the minimum taken per (variant, N).
**Host cores** = process CPU time (all threads, `/proc/self/stat` utime + stime) / wall time
over the timed N2 solve. The rows marked "R = 32" are GG72 with 32 trajectories: the capped
row is the PR's proposed "t = 8, R = 32" check, run with 8 tasks in the same `-t 16` process.

Logs: `logs/Q1_hwq_unset.log`, `logs/Q2_hwq_8.log`, `logs/Q3b_hwq_16.log`. `logs/Q3_hwq_16.log`
is the first HWQ = 16 run, which I set aside: a foreign Julia process (about 70% of one core,
on cores 0 and 6, inside the probe's set) ran during its first cases. It also appears in
Q2's end-of-run list, so Q2's last case (GG72 R = 32) may be slightly perturbed. Q3b ran
with no other busy process at its start or end.

## Results

Aggregate MCS/s (speedup over one trajectory) and host cores in use (out of 16).

| case, R | HWQ unset (4): uncapped | capped8 | HWQ 8: uncapped | capped8 | HWQ 16: uncapped | capped8 |
|---|---|---|---|---|---|---|
| GG72, 64 | 27,756 (5.99) | 23,340 (5.04) | **39,932 (8.52)** | 37,606 (8.02) | 37,163 (7.74) | 37,720 (7.85) |
| compartments, 64 | 7,212 (5.23) | 6,771 (4.91) | **11,361 (8.22)** | 11,091 (8.03) | 10,794 (7.81) | 11,143 (8.07) |
| Zajac, 64 | 1,788 (5.20) | 1,576 (4.58) | 2,535 (7.42) | 2,647 (7.74) | **2,694 (7.88)** | 2,600 (7.60) |
| gg_288 (unfused), 64 | 12,570 (4.98) | 10,234 (4.05) | **13,516 (5.34)** | 12,555 (4.96) | 12,581 (4.99) | 12,634 (5.01) |
| fortuna_80 (unfused), 64 | 2,874 (3.48) | 2,949 (3.57) | 4,499 (5.51) | 4,707 (5.76) | 4,599 (5.62) | **4,790 (5.85)** |
| GG72, 32 | 28,673 (6.08) | 23,713 (5.03) | 37,363 (7.82) | 36,511 (7.64)* | 37,531 (7.83) | **37,900 (7.91)** |

\* possibly perturbed (see above).

| host cores (uncapped / capped8) | HWQ unset | HWQ 8 | HWQ 16 |
|---|---|---|---|
| GG72, 64 | 14.5 / 13.7 | 15.3 / 15.9 | 16.0 / 15.9 |
| compartments, 64 | 14.9 / 13.6 | 14.8 / 15.9 | 16.0 / 15.9 |
| Zajac, 64 | 14.4 / 12.7 | 14.2 / 15.9 | 15.9 / 15.9 |
| gg_288, 64 | 15.0 / **8.1** | 13.5 / **8.6** | 16.4 / **8.8** |
| fortuna_80, 64 | 13.6 / **8.1** | 13.4 / **8.3** | 15.2 / **8.3** |
| GG72, 32 | 14.6 / 13.3 | 13.3 / 15.7 | 16.0 / 15.9 |

The wall time of each timed solve (`w2_s`) and its CPU seconds are in the logs.

## Findings

1. **Raising the queue count is the large, consistent win.** HWQ 8 against unset, uncapped:
   GG72 +44%, compartments +58%, Zajac +42%, gg_288 +8%, fortuna +57%, GG72 R = 32 +30%.
2. **HWQ 8 and HWQ 16 are equal within noise.**
   - Uncapped, 8 against 16: GG72 +7%, compartments +5%, Zajac −6%, gg_288 +7%, fortuna −2%,
     GG72 R = 32 0%.
   - Capped: −0.3%, −0.5%, +2%, −0.6%, −2%, −4%*.
   - No direction holds across cases. The PR's open check (GG72, 8 tasks, R = 32, HWQ 8
     against 16) gives 36,511 against 37,900 (−3.7%, in the possibly perturbed row). Its
     uncapped twin gives 37,363 against 37,531.
3. **At the default 4 queues the cap costs throughput.** Capped against uncapped with HWQ
   unset: GG72 −16%, compartments −6%, Zajac −12%, gg_288 −19%, GG72 R = 32 −17%;
   fortuna +3%. With only 4 HSA queues, 16 streams keep the queues fuller than 8 do.
4. **At HWQ ≥ 8 the cap is throughput-neutral.**
   - HWQ 8: −6%, −2%, +4%, −7%, +5%, −2%.
   - HWQ 16: +1.5%, +3%, −3.5%, +0.4%, +4%, +1%.
5. **The cap saves host CPU only on unfused lattices.**
   - gg_288 and fortuna drop from 13.4–16.4 to 8.1–8.8 cores.
   - On the fused cases the process uses about 16 of 16 cores with either 8 or 16 tasks
     (15.7–15.9 capped at HWQ ≥ 8). Capping to 8 tasks does not free CPUs there.
   - Hypothesis, not measured: a fused trajectory launches one short kernel per MCS and runs
     ahead until HIP blocks on a full queue, and HIP's dispatch path spins. The unfused cases
     wait in `synchronize`, which yields.

## Verdict

- **Do not cap unconditionally.** PR #329 caps on every device run. A user who has not set
  `GPU_MAX_HW_QUEUES` (the default, 4 queues) then loses 6–19% on 5 of 6 rows.
- **Cap only when the effective queue count is ≥ 8, or not at all.**
  - At HWQ ≥ 8 the cap neither gains nor loses throughput (±7%, no consistent sign). Its
    one measured benefit is about 40% fewer busy host cores on unfused lattices.
  - If the cap stays, gate it on `GPU_MAX_HW_QUEUES ≥ 8` in `ENV` at solve time. The
    variable must be in the environment before AMDGPU loads, so `ENV` is the value HIP
    used, unless someone changes it after loading.
  - Dropping the cap is the simpler single path and costs nothing in throughput. Keep it
    only if the host-core saving on unfused ensembles matters to the maintainer.
- **Default `GPU_MAX_HW_QUEUES=8`, not 16.**
  - The two are equal within noise on every case.
  - 8 matches the about 8 queues the hardware keeps resident, so it allocates fewer HSA
    queues per process. That matters when several GPU test lanes share the device; this is
    a reason, not a measurement.
  - The PR's "not measured: HWQ 8" gap is now closed: HWQ 8 matches 16.

## Limits

- One process per HWQ value and one machine (gfx1151). `-t 16` only; t = 32 was not rerun.
- R = 64, plus R = 32 on GG72; R near the task count was not tested.
- Host cores count every process thread, HIP runtime threads included.
- The cap code is the PR's logic evaluated at run time, not the PR branch built. It does the
  same thing, with the constant replaced by a switch.
