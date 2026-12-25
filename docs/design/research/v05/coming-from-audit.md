# Citation audit of `coming_from.md` (#255)

This file gives the source lines behind every grade in `docs/src/coming_from.md`. It merges the
reports of two independent readers, the reconciliation in PR #358 and the second read in that
PR's review. Assembled 2026-12-24.

**Every grade is by inspection.** The readers compared source code. No run compared the
programs, so no grade claims equal results at run time.

## Sources

| Prefix | Path | Revision |
|---|---|---|
| `src/`, `lib/`, `docs/` | this repository | `52475564d` |
| `CP/` | `lib/CorePotts/src/` | same |
| `CC/` | `CompuCell3D/core/CompuCell3D/` in [CompuCell3D](https://github.com/CompuCell3D/CompuCell3D) | `9720568` (4.10.0) |
| `cc3d/` | `cc3d/` in the same repository | same |
| `MO/` | `morpheus/` in [Morpheus](https://gitlab.com/morpheus.lab/morpheus) | `1102780` (`v2.4.1`) |

- Rows are named as on the page, because line numbers of the page change.
- The readers worked on the page and the code at `ded9cdd82`, before the rename to
  PottsDynamics. For this file, the cited lines were read again at `52475564d` and at the
  pinned upstream commits. A script then checked that each cited range exists, and printed its
  first and last line for a comparison with the claim.
- `:120-140` after a file name is a line range. A bare `:120-140` refers to the file named
  before it in the same cell.

**The Readers column** gives the grades of Reader 1 / Reader 2: E (Exact), C (Converted),
L (Closest), N (None). The readers graded the page of `ded9cdd82`. `L→C` is Closest as the row
stood and Converted after that reader's correction. `note` means that the reader described the
item without a grade, `absent` that the reader's report does not have it, and `same` that the
reader gave the page's grades. A page grade that differs from both readers has a reason in the
Note.

## Defaults that differ

| Setting | CC3D | Morpheus | PottsDynamics.jl |
|---|---|---|---|
| Boundary | `cc3d/core/PyCoreSpecs.py:1419-1421`; `CC/Boundary/BoundaryFactory.h:24-33` | `MO/core/lattice.cpp:37-48` | `src/vocabulary.jl:3365-3369` |
| Copy neighborhood | `CC/Potts3D/Potts3D.cpp:1422-1443` | `MO/core/cpm_sampler.cpp:114-127` | `src/compile.jl:1889-1892` |
| Contact neighborhood | `CC/plugins/Contact/ContactPlugin.cpp:61-77` | `MO/core/cpm.cpp:284-292` | `src/vocabulary.jl:3366`; `src/compile.jl:1255` |
| Surface neighborhood | `CC/plugins/SurfaceTracker/SurfaceTrackerPlugin.cpp:65-81`; `CC/plugins/Surface/SurfacePlugin.cpp:23-33` | `MO/core/cpm_shape_tracker.cpp:650-660` | `src/compile.jl:1394-1395` |
| A cell's last site | no test in `CC/Potts3D/Potts3D.cpp:783-875` | `MO/core/celltype.cpp:652-655` | `src/vocabulary.jl:2134-2135`; `CP/drives.jl:264` |
| Condition of an event or a division | the script decides: `cc3d/core/SteppableRegistry.py:138-160` | `MO/core/system.cpp:1916-1919`; `MO/plugins/miscellaneous/cell_division.cpp:37-40` | `src/vocabulary.jl:2708-2710` |

## Conventions

| Topic | Grade | Readers | Upstream | PottsDynamics.jl | Note |
|---|---|---|---|---|---|
| Neighbor orders | Exact, both | E / E | `CC/Boundary/BoundaryStrategy.cpp:890-949`; `MO/core/lattice.cpp:234-247`, `:372-374`, `:559-561`, `:623-625` | `CP/lattice.jl:806-810`, `:918-923`, `:979-984` | The same cumulative distance shells |
| Contact energies | CC3D: Exact. Morpheus: Converted | C / E (CC3D), C (Morpheus) | `CC/plugins/Contact/ContactPlugin.cpp:82-164`; `MO/core/interaction_energy.cpp:220-437`; `MO/core/cpm_shape.cpp:7-38` | `src/codegen.jl:698-723`, `:769-816`; `src/compile.jl:677-731`; `CP/lattice.jl:1144-1180` | Reader 1 gave one grade for both programs, and names CC3D as Exact |
| Copy attempts | CC3D: Exact. Morpheus: Closest | C / E | `CC/Potts3D/Potts3D.cpp:783-808`; `MO/core/edge_tracker.h:71-84`, `:91-106`; `MO/core/edge_tracker.cpp:268-312` | `CP/sequential.jl:23-38`; `CP/proposal_laws.jl:103-106` | CC3D: source first or target first is the same law for a symmetric neighborhood. Morpheus is lower than both readers, because of [finding 1](#findings-of-this-audit) |
| Monte Carlo step (MCS) | CC3D: Converted. Morpheus: Closest | L / E | `CC/Potts3D/Potts3D.cpp:718`, `:753-755`, `:793-797`; `MO/core/edge_tracker.h:86-89`; `MO/core/edge_tracker.cpp:268-282` | `CP/sequential.jl:17-23`; `src/vocabulary.jl:3592-3595` | CC3D counts attempts at frozen sites; they do nothing. For Morpheus, see [finding 1](#findings-of-this-audit) |
| Acceptance | CC3D: Exact. Morpheus: Exact for `T > 0`, Closest at `T = 0` | E / E (CC3D), L at `T = 0` | `CC/Potts3D/DefaultAcceptanceFunction.h:24-34`; `MO/core/cpm_sampler.cpp:494-502` | `CP/algorithms.jl:129-135` | Morpheus accepts each `dE <= 0` |
| Temperature per kind | CC3D: Exact. Morpheus: None | E / E (CC3D), N (Morpheus) | `CC/Potts3D/StandardFluctuationAmplitudeFunctions.cpp:19-95`; `CC/PottsParseData.h:103`; `MO/core/cpm_sampler.cpp:97-99` | `src/codegen.jl:1726-1743` | Morpheus requires a homogeneous temperature |

## CompuCell3D

| Row | Grade | Readers | CC3D | PottsDynamics.jl | Note |
|---|---|---|---|---|---|
| `Dimensions`, `Boundary_x` | Exact on square lattices, Closest on hexagonal ones | C / C | `CC/Simulator.cpp:857-900`; `CC/Boundary/BoundaryFactory.h:24-33`; `CC/Boundary/BoundaryStrategy.cpp:245-269` | `src/vocabulary.jl:3365-3379`; `CP/lattice.jl:20-31`, `:45-56` | The readers' conversion was the default, which the row now states |
| `NeighborOrder` | Exact | L (copies: E) / C | `CC/Potts3D/Potts3D.cpp:165-170`, `:1433-1443` | `src/compile.jl:1889-1892`; `src/problem.jl:705-717` | The row now claims the copies only |
| `Temperature` / `FluctuationAmplitude` | Exact | E / E | `CC/Potts3D/Potts3D.cpp:1379-1395` | `src/codegen.jl:1726-1754` | |
| `KBoltzman` | Converted | note / note | `CC/Potts3D/Potts3D.cpp:1407-1410`; `CC/Potts3D/DefaultAcceptanceFunction.h:32` | `CP/algorithms.jl:129-135` | Both readers give `T = k T` |
| `Offset` | Exact for `T > 0`, Closest at `T ≤ 0` | same / same | `CC/Potts3D/DefaultAcceptanceFunction.h:24-34`; `CC/Potts3D/Potts3D.cpp:1403-1406` | `CP/algorithms.jl:129-135` | |
| `Steps` | Converted | L / C | `cc3d/CompuCellSetup/simulation_setup.py:648`, `:663-664`; `cc3d/CompuCellSetup/persistent_globals.py:31`; `CC/main.cpp:141-143` | `CP/problem.jl:178-180`, `:1664-1671` | Exact count after the stated `steps - 1` |
| `CellType`, `Freeze` | Exact | E / E | `CC/plugins/CellType/CellTypePlugin.cpp:90-95`; `CC/Potts3D/Potts3D.cpp:793-797`, `:820-824`, `:1362-1371` | `src/macro.jl:1109-1114`; `src/problem.jl:2252-2257`; `CP/sequential.jl:27`, `:35` | |
| `Volume` | Exact | E / E | `CC/plugins/Volume/VolumePlugin.cpp:140-160`, `:179-195`, `:221-242` | `src/vocabulary.jl:3644-3646`; `src/compile.jl:2850-2854` | |
| `Surface` | Exact on square lattices, Converted on 2D hexagonal ones and with `ScaleSurface` | C (square: E) / C | `CC/plugins/Surface/SurfacePlugin.cpp:122-124`, `:142-170`, `:201-206`; `CC/plugins/SurfaceTracker/SurfaceTrackerPlugin.cpp:65-81`; `CC/Boundary/BoundaryStrategy.cpp:533-541` | `src/compile.jl:1394-1395`; `src/codegen.jl:788-796`, `:818-827` | `0.6204 = sqrt(2 / (3√3))`. See [finding 4](#findings-of-this-audit) for the order |
| `Contact` | Exact | E / E | `CC/plugins/Contact/ContactPlugin.cpp:61-77`, `:125-163` | `src/vocabulary.jl:3655`; `src/codegen.jl:769-816` | |
| `Contact` with `WeightEnergyByDistance` | Converted | note / note | `CC/plugins/Contact/ContactPlugin.cpp:57-59`, `:94-124` | `CP/lattice.jl:870-873`; `src/codegen.jl:703` | Reader 1 says that the old row did not map it, and Reader 2 names `Weighted`. PR #358's review agreed with the new row |
| `ContactInternal`, compartments | Converted | C / C | `CC/plugins/ContactInternal/ContactInternalPlugin.cpp:68-104`, `:158-170`; `CC/plugins/Contact/ContactPlugin.cpp:135-153` | `CP/compartments.jl:39`, `:83-86`; `docs/src/manual/energy.md:183-215` | |
| `Connectivity` | Exact on a periodic 2D square lattice, Closest at closed edges | L / L→E in the interior | `CC/plugins/Connectivity/ConnectivityPlugin.cpp:27-29`, `:42-108`, `:143-145` | `src/vocabulary.jl:1794-1821`, `:2007-2017`; `CP/shell.jl:413-425` | See [notes](#connectivity) |
| `ConnectivityGlobal` | Closest | note / note | `CC/plugins/ConnectivityGlobal/ConnectivityGlobalPlugin.cpp:34-39`, `:120-215`, `:579-604`; `CC/Potts3D/Potts3D.cpp:870-874` | `src/vocabulary.jl:1850-1889`; `CP/pieces.jl:485-501` | A veto, not an energy. Both readers asked for this row |
| `LengthConstraint` (2D) | Exact, except across a periodic edge | E (hexagonal: C) / E | `CC/plugins/LengthConstraint/LengthConstraintPlugin.cpp:226-321` | `CP/geometry.jl:600-603`, `:664-681` | The exception is a reading of one function: it adds raw coordinates with no minimum image. Not traced further |
| `ExternalPotential` `CenterOfMassBased` | Exact, except for a cell's last site | same / same | `CC/plugins/ExternalPotential/ExternalPotentialPlugin.cpp:173-218`, `:220-269`, `:271-310` | `src/vocabulary.jl:3993-4001`; `src/lower.jl:912-919`; `CP/geometry.jl:398-410` | For the last site, CC3D uses `zCM` for y (`CC/plugins/ExternalPotential/ExternalPotentialPlugin.cpp:186`, `:233`, `:284`). PottsDynamics.jl gives 0 |
| `ExternalPotential` without `Algorithm` | None | note / absent | `CC/plugins/ExternalPotential/ExternalPotentialPlugin.cpp:76-89`, `:106-114`, `:563` | no counterpart | |
| `Chemotaxis` | Exact for `regular`, Converted for `merks` and `reciprocated` | L (`regular`: E) / L→C | `CC/plugins/Chemotaxis/ChemotaxisPlugin.cpp:18`, `:222-228`, `:427-512`, `:514-605`, `:608-729` | `src/vocabulary.jl:3670-3679`; `CP/drives.jl:73-76` | See [notes](#chemotaxis-in-cc3d) |
| `SaturationCoef`, `SaturationLinearCoef` | Exact | E / E | `CC/plugins/Chemotaxis/ChemotaxisPlugin.cpp:337-353` | `CP/drives.jl:99`, `:121` | |
| `FocalPointPlasticity` | Closest | L / L | `CC/plugins/FocalPointPlasticity/FocalPointPlasticityPlugin.cpp:263-267`, `:285-321`, `:401-490`, `:610-627`, `:883-912`, `:986-1006` | `CP/relationships.jl:400-412`, `:484-499`; `src/codegen.jl:903-943`; `src/vocabulary.jl:2462-2476` | The link energy is the same. The making and breaking of links differ |
| `DiffusionSolverFE` | Converted | C / C | `CC/steppables/PDESolvers/DiffusionSolverFE.cpp:135-191`, `:232-264`; `CC/steppables/PDESolvers/DiffusionSolverFE_CPU.cpp:785-825`, `:981-987`, `:1133-1134` | `lib/LatticePDE/src/lower.jl:510`, `:515-524`; `lib/LatticeFields/src/problems/group.jl:545-550` | See [notes](#fields-in-cc3d) |
| `SecretionData` | Converted | C / C | `CC/steppables/PDESolvers/DiffusionSolverFE.cpp:160-188`; `CC/steppables/PDESolvers/DiffusionSolverFE_CPU.cpp:147-159`, `:793-807` | `src/fields.jl:7-13` | The same amount per MCS. CC3D adds it after each diffusion substep |
| `UniformInitializer`, `BlobInitializer` | Closest | L / L | `CC/steppables/UniformFieldInitializer/UniformFieldInitializer.cpp:87-151`; `CC/steppables/BlobFieldInitializer/BlobFieldInitializer.cpp:151-206` | `src/layouts.jl:570-620`, `:904-920` | |
| PIF initializer / PIF dumper | Converted | C / E for 8 columns, else L | `CC/steppables/PIFInitializer/PIFInitializer.cpp:72-125`; `CC/steppables/PIFDumper/PIFDumper.cpp:63-78` | `CP/piff.jl:44-96`, `:136-166` | |
| `MitosisSteppable`, major/minor axis | Exact for the plane, not for the sites on it | E / E | `CC/steppables/Mitosis/MitosisSteppable.cpp:215-263`, `:465-477` | `src/vocabulary.jl:2713-2716`; `CP/lifecycle.jl:793-798`, `:1006-1019` | See [finding 3](#findings-of-this-audit) for the sites on the plane |
| `MitosisSteppable`, `divide_cell_random_orientation` | Closest | L / L | `CC/steppables/Mitosis/MitosisSteppable.cpp:480-494` | `CP/lifecycle.jl:799-806`, `:957-966` | In 2D the CC3D normal has a uniform `sin φ` and `cos φ ≥ 0` |
| Python steppable updating `cell.dict` | Converted | C / C | `cc3d/CompuCellSetup/simulation_setup.py:663-674`; `cc3d/core/SteppableRegistry.py:138-160` | `src/schedule.jl:3-15`; `src/vocabulary.jl:4106-4109` | |
| Python steppable changing `targetVolume` | Converted | C / C | `CC/plugins/Volume/VolumePlugin.cpp:221-242`; `cc3d/core/SteppableRegistry.py:138-160` | `src/vocabulary.jl:3644-3646`, `:4106-4109` | |
| Steppable `frequency` | Converted | L (C with `execute_step_at_mcs_0`) / C | `cc3d/core/SteppableRegistry.py:138-143`; `cc3d/CompuCellSetup/simulation_setup.py:648-674` | `src/vocabulary.jl:2589-2624`; `src/codegen.jl:3162-3185` | `@before_mcs` removes the shift by one MCS. See the [second read](#second-read-of-the-additions) |
| SBML / RoadRunner ODEs per cell | Closest | C / L | `cc3d/core/RoadRunnerPy.py:30-43`; `cc3d/core/SBMLSolverHelper.py:155-180` | `src/solvers.jl:92-109`; `src/vocabulary.jl:3456-3460`; `src/problem.jl:185-191` | The page takes the lower grade: another solver |
| `stop_simulation` | Converted | C / C | `cc3d/CompuCellSetup/simulation_utils.py:34-40`; `cc3d/CompuCellSetup/simulation_setup.py:651-655` | `CP/problem.jl:2192-2198` | |
| Parameter scans | Converted | C / C | `cc3d/core/param_scan/parameter_scan_run.py:46` | `CP/problem.jl:421-424`; `CP/ensembles.jl:840-844`; `docs/src/tutorials/scans.md:73-100` | Purpose only |

### Order of one MCS in CC3D

| Statement | CC3D | PottsDynamics.jl |
|---|---|---|
| A script makes no copies at MCS 0 | `cc3d/CompuCellSetup/simulation_setup.py:663-664` | |
| The C++ executable makes `N` MCS | `CC/main.cpp:141-143` | |
| `simservice` steps from step 0 on | `cc3d/CompuCellSetup/CC3DPy.py:118-124`; `cc3d/core/simservice/CC3DSimService.py:196` | |
| Copies, then field solvers, then Python steppables | `CC/Simulator.cpp:527-535`; `cc3d/CompuCellSetup/simulation_setup.py:664-674` | `src/vocabulary.jl:4106-4109`; `CP/phases.jl:650-656` |

### Chemotaxis in CC3D

| Form on the page | CC3D | Evidence |
|---|---|---|
| `regular`: `kinds = (k,)` | `CC/plugins/Chemotaxis/ChemotaxisPlugin.cpp:440`, `:473-497` | Both readers: Exact |
| `merks`: `when = (kind[new] == k) \| (kind[old] == k)` | `CC/plugins/Chemotaxis/ChemotaxisPlugin.cpp:645-668`, `:698-722` | Both readers name this form |
| `merks` with `ChemotactTowards="Medium"`, one type | `CC/plugins/Chemotaxis/ChemotaxisPlugin.cpp:653`, `:707`; `CC/plugins/Chemotaxis/ChemotaxisData.h:133-145` | Both readers name this form |
| `merks`, several types, one table `χ[kind]` | `CC/plugins/Chemotaxis/ChemotaxisPlugin.cpp:645-668`, `:698-722` | Second read: agree, only without `ChemotactTowards` |
| `merks`, every list only `Medium`, one table | `CC/plugins/Chemotaxis/ChemotaxisPlugin.cpp:653`, `:707`; `CC/plugins/Chemotaxis/ChemotaxisData.h:133-145` | Second read: agree |
| `merks`, any lists, table of two kinds `χ[k, l]` | `CC/plugins/Chemotaxis/ChemotaxisPlugin.cpp:645-668`, `:698-722`; `CC/plugins/Chemotaxis/ChemotaxisData.h:133-145` | Second read: agree |
| `reciprocated`, any lists, table of two kinds | `CC/plugins/Chemotaxis/ChemotaxisPlugin.cpp:546-561`, `:584-599` | Second read: agree |
| Not covered: data per cell from Python | `CC/plugins/Chemotaxis/ChemotaxisPlugin.cpp:445-470`, `:620-642`, `:670-696`, `:737-755` | Found in the second read |
| Not covered: `DisallowChemotaxisBetweenCompartments` | `CC/plugins/Chemotaxis/ChemotaxisData.h:126-131`; read from XML at `CC/plugins/Chemotaxis/ChemotaxisPlugin.cpp:130-133`, `:162-164` | Found in the second read |

- **Sign.** CC3D adds `λ (c[source] - c[target])` (`CC/plugins/Chemotaxis/ChemotaxisPlugin.cpp:332-335`),
  which is `-λ (c[target] - c[source])`.
- **Meaning of `χ[k, l]`.** In `okToChemotact`, an empty list allows every type, and the medium
  is type 0. The losing cell is tested with the two cells exchanged.
- **Asymmetric table.** `src/vocabulary.jl:352-357` and `:461-471`.
- **Check in PR #358.** Its author compared the four table forms with a transcription of CC3D's
  rule for all 15 ordered pairs of kinds. They agree to rounding. This checks the reading of
  the source, not a run of CC3D.

### Connectivity

| Statement | Source |
|---|---|
| Fixed energy of 64, no XML read, no cell type | `CC/plugins/Connectivity/ConnectivityPlugin.cpp:27-29`, `:69`, `:102-106` |
| It is an energy: the value is added to ΔH | `CC/plugins/Connectivity/ConnectivityPlugin.cpp:19`; `CC/Potts3D/EnergyFunctionCalculator.cpp:74-84` |
| Versions 4.3.1 to 4.6.0 use `<Penalty>` | D-191; `docs/src/manual/connectivity.md:206-228`. Not in the pinned revision |
| Closed edges read the site (0, 0, 0) | `CC/plugins/Connectivity/ConnectivityPlugin.cpp:48`, `:75-83` |
| 3D is an error | `CC/plugins/Connectivity/ConnectivityPlugin.cpp:143-145` |

### Fields in CC3D

| Statement | CC3D | PottsDynamics.jl |
|---|---|---|
| Substep count | `CC/steppables/PDESolvers/DiffusionSolverFE.cpp:143-144`, `:233-250` | `lib/LatticeFields/src/problems/group.jl:543-550` |
| 2D hexagonal stencil, `Dc = 1.5 * D` | `CC/steppables/PDESolvers/DiffusionSolverFE_CPU.cpp:981-987`; the unused factor: `CC/steppables/PDESolvers/DiffusionSolverFE.cpp:252-264` | `lib/LatticePDE/src/lower.jl:512-525` |

### Temperature in detail

| Item | Grade | Readers | CC3D | PottsDynamics.jl |
|---|---|---|---|---|
| `Min` / `Max` / `ArithmeticAverage` | Exact | E / E | `CC/Potts3D/StandardFluctuationAmplitudeFunctions.cpp:19-95`, `:103-179`, `:187-270` | `src/codegen.jl:1726-1743`; `src/vocabulary.jl:3572-3582`, `:3602-3604` |
| The medium never contributes | Exact | E / E | `CC/Potts3D/StandardFluctuationAmplitudeFunctions.cpp:35-47`, `:119-131`, `:203-216` | `src/codegen.jl:1736-1738` |
| A type that is not listed uses the global `Temperature` | Exact | disagreement 4 | `CC/Potts3D/Potts3D.h:482-485` | write the value in `Tk` |
| Per-cell `fluctAmpl` | Exact | E / E | `CC/Potts3D/StandardFluctuationAmplitudeFunctions.cpp:30-45`; default −1: `CC/Potts3D/Cell.cpp:29` | `src/codegen.jl:1729-1738` |
| `Anneal` | Converted, C++ executable only | C / C | `CC/Simulator.cpp:576-582`; `CC/main.cpp:144`; `cc3d/CompuCellSetup/simulation_setup.py:692-701`; `cc3d/core/simservice/CC3DSimService.py:223-230` | `CP/problem.jl:421-424`; `docs/src/manual/callbacks.md:8` |
| Default 0 in XML, 10 in PyCoreSpecs | Exact | E / E | `CC/PottsParseData.h:93`; `cc3d/core/PyCoreSpecs.py:1417` | |

## Morpheus

| Row | Grade | Readers | Morpheus | PottsDynamics.jl | Note |
|---|---|---|---|---|---|
| (built in) a cell's last site | Exact | note / note | `MO/core/celltype.cpp:652-655` | `src/vocabulary.jl:2134-2135`; `CP/drives.jl:264` | Both readers asked for this row |
| `Lattice`, `Size`, `BoundaryConditions` | Exact when periodic, Closest with `noflux`; `constant`: None | C / C | `MO/core/lattice.cpp:37-48`, `:255-268`; `MO/core/lattice.h:169-196` | `src/vocabulary.jl:3365-3379`; `CP/lattice.jl:45-56`, `:481-498` | Closest because of the walls ([notes](#closed-edges-and-domains)) |
| `ShapeSurface` `Neighborhood Order` | Exact, except for the surface with `compat-cc3d` | E / E | `MO/core/cpm.cpp:284-303`; `MO/core/lattice.cpp:372-374`; `MO/core/interaction_energy.cpp:157` | `CP/lattice.jl:918-923`, `:979-984`; `src/compile.jl:1255`, `:1394-1395` | See [finding 2](#findings-of-this-audit) for `compat-cc3d` |
| `Domain` (circle, image) | Closest | C / C | `MO/core/domain.cpp:91-110`, `:140-148`; `MO/core/lattice_data_layer.cpp:184-211`, `:391-401` | `CP/lattice.jl:67-70`, `:175-186`, `:506-511` | Lower than both readers: the outside acts as medium |
| `CellType` `"biological"` / `"medium"` | Converted | C / C | `MO/core/cpm.cpp:175-190`; `MO/core/celltype.h:304-308` | `src/macro.jl:1093-1118` | |
| `VolumeConstraint` | Exact | E / E | `MO/plugins/shape/volume_constraint.cpp:12-24` | `src/vocabulary.jl:3644-3646`; `src/compile.jl:2850-2854` | |
| `SurfaceConstraint mode="surface"` | Converted; `exponent`: None | N→C / L→C | `MO/core/cpm_shape_tracker.h:36`; `MO/core/cpm_shape_tracker.cpp:77-82`; `MO/plugins/shape/surface_constraint.cpp:36-63` | `src/vocabulary.jl:159-172`; `src/compile.jl:677-716` | |
| `SurfaceConstraint mode="aspherity"` | Exact | E / C | `MO/plugins/shape/surface_constraint.cpp:22-33`, `:48-54`, `:79-99` | `src/vocabulary.jl:3799-3809`; `CP/lattice.jl:1119-1124` | The conversion of Reader 2 is the 0.05 % in the length constant, which the row states |
| `Contact type1 type2 value` | Converted | C / C | `MO/core/interaction_energy.cpp:153-158`, `:202-217`, `:220-437`; `negative`: `:30`, `:433-434` | `src/compile.jl:718-727` | |
| `MetropolisKinetics temperature` | Exact for `T > 0`, Closest at `T = 0` | same / E, with the note on ties | `MO/core/cpm_sampler.cpp:305`, `:494-502` | `CP/algorithms.jl:129-135` | |
| `MetropolisKinetics yield` | Converted for a constant `Y` and `T > 0`; an expression: None | same / E for a constant | `MO/core/cpm_sampler.cpp:31-34`, `:492-494` | `CP/algorithms.jl:11-14`, `:129-135`; `src/vocabulary.jl:3597` | |
| `MCSDuration` | Exact | E / C | `MO/core/cpm_sampler.cpp:11-12`, `:58-62` | `src/vocabulary.jl:3598-3601`; `src/codegen.jl:216-217` | |
| `MCS Neighborhood` | Exact | E / E | `MO/core/cpm_sampler.cpp:114-131` | `src/compile.jl:1889-1892` | |
| `Property` (cell scope) | Converted | C / C | `MO/core/property.h:194-210`; `MO/core/property.cpp:8-9` | `src/macro.jl:1198-1240` | |
| `Field` with `Diffusion rate` | Closest | C / L | `MO/core/fwd_euler_ad_solver.cpp:105-132`, `:264-265`; `MO/core/time_scheduler.cpp:464-471` | `lib/LatticePDE/src/lower.jl:510`; `lib/LatticeFields/src/problems/algorithms.jl:38-43` | Another substep rule |
| `System` with `DiffEqn` | Closest | C / L | `MO/core/system.cpp:36-70`, `:118-123` | `src/macro.jl:1512-1527`; `src/solvers.jl:100-109`, `:541-547` | The tableaus were not compared |
| `Rule` | Closest | C / L | `MO/core/system.cpp:125-128`; `MO/core/time_scheduler.cpp:190-194`, `:464-471` | `src/schedule.jl:3-15`; `src/vocabulary.jl:4106-4109` | |
| `Equation` | Converted | L / L | `MO/core/equation.cpp:18-29` | `docs/src/manual/equations.md:181`; `src/vocabulary.jl:4090-4096` | The readers graded the old target, `@after_mcs`. Both name `y ~ expr` or `@observed` as the right one |
| `Event` with `Condition` | Converted for one check per MCS; `delay`: None | L / L | `MO/core/system.cpp:1908-1919`, `:1973-1995` | `src/vocabulary.jl:2589-2624`; `src/schedule.jl:3-15` | The readers graded a bare `ifelse`. Both name the stored condition as the fix |
| `Chemotaxis` | Converted for `source-to-target`; other directions: None | L→C / L→C | `MO/plugins/motility/chemotaxis.cpp:20-25`, `:49-95`; `MO/core/celltype.cpp:678-695`; `MO/core/cpm_sampler.cpp:482-490` | `src/vocabulary.jl:3670-3679` | Two terms, one for each cell |
| `Chemotaxis` with `saturation` | Converted | response E / response E | `MO/plugins/motility/chemotaxis.cpp:86-89` | `CP/drives.jl:121` | |
| `Protrusion` | Closest | L / L | `MO/plugins/motility/protrusion.cpp:37-52`, `:54-86`, `:89-99`, `:103-113` | `lib/PottsModels/src/wortel_act.jl:78-84`; `src/vocabulary.jl:1547-1548` | |
| `Haptotaxis` | Exact | E / E | `MO/plugins/motility/haptotaxis.cpp:26-36` | `src/vocabulary.jl:4028-4043` | |
| `CellDivision` | Converted in 2D, except for sites on the plane; Closest in 3D | L→C / L→C in 2D | `MO/core/celltype.cpp:496-527`, `:547-579`; `MO/plugins/miscellaneous/cell_division.cpp:110-151`; `MO/plugins/miscellaneous/cell_division.h:36-40` | `src/vocabulary.jl:2712-2716`; `CP/lifecycle.jl:793-806`, `:809-815` | See [notes](#division-planes) |
| `ConnectivityConstraint` | Exact on hexagonal lattices, Closest on square and cubic ones | same / same | `MO/plugins/shape/connectivity_constraint.cpp:52-100`, `:101-134` | `CP/shell.jl:493-517`; `src/vocabulary.jl:1835-1848` | |
| `FreezeMotion` | Exact | E / E | `MO/plugins/motility/freeze_motion.cpp:14-20`; `MO/core/celltype.cpp:657-673` | `src/vocabulary.jl:4067-4085` | |
| `HomophilicAdhesion` | Converted; `equilibriumConstant`: None | C / C | `MO/plugins/interaction/homophilic_adhesion.cpp:17-30` | `src/vocabulary.jl:3708-3710` | |
| `HeterophilicAdhesion` | Converted; `equilibriumConstant`: None | C / C | `MO/plugins/interaction/heterophilic_adhesion.cpp:17-38` | `src/vocabulary.jl:3736-3740` | |
| `AddonAdhesion` | Converted | C / C | `MO/plugins/interaction/add_on_adhesion.cpp:14-20` | `src/vocabulary.jl:3771-3773` | |
| `DirectedMotion` | Exact for the three listed values; the others: None | E for the three / same | `MO/plugins/motility/directed_motion.cpp:21-35`, `:48-62`; `MO/core/cell_update.cpp:98-106`, `:128-169`; `MO/core/cpm_sampler.cpp:23-26` | `src/vocabulary.jl:3943-3966` | |
| `MechanicalLink` | Closest | L / L | `MO/plugins/interaction/mechanical_link.cpp:99-165`, `:167-202` | `CP/relationships.jl:400-412`; `src/vocabulary.jl:2462-2476` | |
| `InitRectangle`, `InitCircle` (random) | Closest | L / L | `MO/plugins/initialization/init_rectangle.cpp:91-118`; `MO/plugins/initialization/init_circle.cpp:49-88`, `:134-150` | `src/layouts.jl:904-968`, `:1186-1197` | |
| `rand_uni(a, b)` | Exact in distribution | E / E | `MO/core/symbol.cpp:126`; `MO/core/expression_evaluator.cpp:292-294`; `MO/core/random_functions.cpp:16-19` | `src/vocabulary.jl:1303-1310`; `CP/rng.jl:211-212` | `[a, b)` in Morpheus, the open interval here |
| `ParamSweep` | Converted | C / C | `gui/morpheusML/paramsweepmodel.h:55` (outside `MO/`) | `CP/problem.jl:421-424`; `CP/ensembles.jl:840-844` | Purpose only |
| `Logger`, `Gnuplotter` | Converted | C / C | `MO/plugins/analysis/logger2.h:364`; `MO/plugins/analysis/gnuplotter.h:285` | `CP/problem.jl:2202-2216`; `CP/plotting.jl:7-14` | Purpose only |

### Energies per boundary length

| Statement | Morpheus | PottsDynamics.jl |
|---|---|---|
| The constants; 11.31 for order 4 on a square lattice | `MO/core/cpm_shape.cpp:9-15` | `CP/lattice.jl:1119-1124`, `:1161-1180` |
| `norm`, `magno`, `size`, `none`, `compat-cc3d` (alias `classic`) | `MO/core/cpm.cpp:308-325`; `MO/core/cpm_shape.cpp:19-36`; the schema: `MO/core/cpm_sampler.xsd:25-32` | `src/compile.jl:677-731` |
| `per_length` divides the whole term, so `J` is divided once | | `src/compile.jl:720-727` |

### Chemotaxis in Morpheus

| Statement | Morpheus | PottsDynamics.jl |
|---|---|---|
| Both flags are true by default | `MO/plugins/motility/chemotaxis.cpp:20-25` | |
| One term for each cell of the copy | `MO/core/celltype.cpp:678-695`; `MO/core/cpm_sampler.cpp:482-490` | `src/vocabulary.jl:3670-3679` |
| `contact-inhibition` | `MO/plugins/motility/chemotaxis.cpp:27-29`, `:56-61` | |

### Division planes

| Statement | Morpheus | PottsDynamics.jl |
|---|---|---|
| `major` and `minor` name the normal | `MO/core/celltype.cpp:500-508`; `MO/plugins/miscellaneous/cell_division.h:37-38` | `src/vocabulary.jl:2713-2715`; `CP/lifecycle.jl:793-798` |
| Axes are sorted from long to short, so 3D `minor` is the middle axis | `MO/core/cpm_shape_tracker.cpp:546-559` (3D), `:608-622` (2D) | |
| 3D `random` favors the poles | `MO/core/celltype.cpp:509-517`; `MO/core/vec.h:212-217` | `CP/lifecycle.jl:961-966` |
| Two new cell numbers, and shared sites on the plane | `MO/core/celltype.cpp:529-536`, `:566-579` | `CP/lifecycle.jl:812-815`; `docs/src/manual/lifecycle.md:27-29` |

Morpheus's own documentation calls the 3D `minor` normal the shortest axis
(`MO/plugins/miscellaneous/cell_division.h:38`). The code takes `axes[1]`, and the page follows
the code.

### Events that fire once

| Statement | Morpheus | PottsDynamics.jl |
|---|---|---|
| `trigger="on-change"` is the default | `MO/core/system.cpp:1916-1919`; `MO/plugins/miscellaneous/cell_division.cpp:37-40` | |
| It fires when the condition turns true | `MO/core/system.cpp:1977-1988`; `MO/plugins/miscellaneous/cell_division.cpp:122-137` | |
| The daughters inherit the history | `MO/plugins/miscellaneous/cell_division.cpp:128`; `MO/core/celltype.cpp:583-586` | `docs/src/manual/lifecycle.md:28` |

### Closed edges and domains

| Statement | Morpheus | PottsDynamics.jl |
|---|---|---|
| Missing neighbors read as medium | `MO/core/lattice_data_layer.cpp:50-58`; `MO/core/cpm_layer.cpp:52-75` | |
| They count in contacts and surface | `MO/core/interaction_energy.cpp:291-329`; `MO/core/cpm_shape_tracker.cpp:298-308` | skipped: `CP/lattice.jl:481-498`, `:640-647` |
| The outside of a domain reads as medium | `MO/core/lattice_data_layer.cpp:205-208` | skipped: `CP/lattice.jl:506-511` |
| The frozen border | | `src/layouts.jl:1122-1142`; `CP/sequential.jl:35`; `src/problem.jl:2252-2257` |

### Protrusion and `WortelAct`

| Statement | Morpheus | PottsDynamics.jl |
|---|---|---|
| Geometric mean, decay by 1 per MCS | `MO/plugins/motility/protrusion.cpp:37-52`, `:103-113` | `lib/PottsModels/src/wortel_act.jl:78-84` |
| Retractions into the medium give 0 | `MO/plugins/motility/protrusion.cpp:64-66` | charged: `lib/PottsModels/src/wortel_act.jl:82` |
| Terms cancel between two like cells | `MO/plugins/motility/protrusion.cpp:71-83` | one term: `lib/PottsModels/src/wortel_act.jl:82` |
| An accepted copy resets target and source | `MO/plugins/motility/protrusion.cpp:89-99` | target only: `lib/PottsModels/src/wortel_act.jl:83` |

### Adhesion molecules

| Statement | Morpheus | PottsDynamics.jl |
|---|---|---|
| `+s · min` in the code | `MO/plugins/interaction/homophilic_adhesion.cpp:27`; `MO/plugins/interaction/heterophilic_adhesion.cpp:34` | `src/vocabulary.jl:3709`, `:3738-3739` |
| The shipped examples with −500 and −10 | `Examples/CPM/ConvergentExtension.xml:59`; `Examples/Multiscale/ExcitableTissue.xml:111` (outside `MO/`) | |
| Homophilic and heterophilic `strength` is read at one cell | `MO/plugins/interaction/homophilic_adhesion.cpp:27`; `MO/plugins/interaction/heterophilic_adhesion.cpp:34` | |
| `AddonAdhesion` reads `strength` at both cells | `MO/plugins/interaction/add_on_adhesion.cpp:16-19` | `src/vocabulary.jl:3772` |
| Each plugin belongs to one `Contact` pair | `MO/core/interaction_energy.cpp:298-304` | acts on every contact: `src/codegen.jl:769-816` |

## Disagreements settled from the source

The two readers differed on five points. The builder of PR #358 settled each one by reading the
cited code, and confirmed a sixth point the same way. The lines were opened again for this file.

| # | Question | Result | Source |
|---|---|---|---|
| 1 | CC3D 2D hexagonal diffusion: `D·√3/2` (Reader 1) or `1.5 D` (Reader 2) | `1.5 D`. The solver sets a scaling factor, and no other line of the solver reads it | `CC/steppables/PDESolvers/DiffusionSolverFE.cpp:252-264`; `CC/steppables/PDESolvers/DiffusionSolverFE_CPU.cpp:981-987`; `lib/LatticePDE/src/lower.jl:515-524` |
| 2 | Morpheus chemotaxis: one drive with a table (Reader 1) or two drives (Reader 2) | The same law. The page gives both forms | `MO/core/celltype.cpp:678-695`; `MO/plugins/motility/chemotaxis.cpp:49-95` |
| 3 | CC3D hexagonal lengths: a factor 1.0746 (Reader 1) or none (Reader 2) | None: hexagonal coordinates have unit spacing. The plugins never apply `lengthMF`. The surface factor 0.6204 is real | `CC/Boundary/BoundaryStrategy.cpp:245-269`, `:538-541`; `CC/plugins/LengthConstraint/LengthConstraintPlugin.cpp:239`; `CC/plugins/Surface/SurfacePlugin.cpp:157-161` |
| 4 | A CC3D type with no amplitude in the XML: the global `Temperature` is never read (Reader 1) or is used (Reader 2) | Used | `CC/Potts3D/Potts3D.h:482-485` |
| 5 | Morpheus contacts and surface: separate neighborhoods (Reader 1) or one (Reader 2) | One: `ShapeSurface`. The exception is `scaling="compat-cc3d"` ([finding 2](#findings-of-this-audit)) | `MO/core/interaction_energy.cpp:157`; `MO/core/cpm_shape_tracker.cpp:77-82`, `:650-660` |
| 6 | Morpheus `major` / `minor`: opposite to our names (both readers) | Confirmed from the inertia tensor. In 3D, `minor` is the middle axis | `MO/core/celltype.cpp:500-508`; `MO/core/cpm_shape_tracker.cpp:546-559`, `:608-622` |

## Second read of the additions

#255 asks for two readers on each `Exact` or `Converted` row. PR #358 added four forms that no
reader's report has. The PR's reviewer read them against the source: first at `46d1bc8fb`, then
the changed lines at `671dcfc6a`.

| Addition | Result (by inspection) | Upstream | PottsDynamics.jl |
|---|---|---|---|
| `reciprocated` as two drives | Agree, Converted, only without `ChemotactTowards` | `CC/plugins/Chemotaxis/ChemotaxisPlugin.cpp:514-605`; `MO/plugins/motility/chemotaxis.cpp:49-95`; `MO/core/celltype.cpp:678-695` | `src/vocabulary.jl:3670-3679` |
| `merks` and `reciprocated` tables for `ChemotactTowards` | At `46d1bc8fb`: changes required, because the table of one kind was wrong with `ChemotactTowards`. At `671dcfc6a`, with the tables of two kinds: agree, Converted, for the linear formula and settings per type | `CC/plugins/Chemotaxis/ChemotaxisPlugin.cpp:546-561`, `:584-599`, `:645-668`, `:698-722`; `CC/plugins/Chemotaxis/ChemotaxisData.h:133-145` | `src/vocabulary.jl:352-357`, `:461-471` |
| `@before_mcs Every(n)` for `frequency` | Agree, Converted. Steppables with `runBeforeMCS` are not covered | `cc3d/core/SteppableRegistry.py:138-143`, `:173-176`; `cc3d/CompuCellSetup/simulation_setup.py:648-674` | `src/codegen.jl:3162-3185`; `CP/phases.jl:654-656` |
| Frozen border for Morpheus walls | Agree for contact energy and surface. If a `BoundaryValue` names another medium type, `J[A, wall]` must use that type | `MO/core/lattice_data_layer.cpp:50-58`, `:132-162`; `MO/core/interaction_energy.cpp:220-437`; `MO/core/cpm_shape_tracker.cpp:298-308` | `src/layouts.jl:1122-1142`; `CP/sequential.jl:32-35`; `src/problem.jl:2252-2257` |

The review also agreed with the rewritten rows for `Surface`, `Contact`,
`WeightEnergyByDistance`, `Haptotaxis` and the three adhesion plugins.

## Findings of this audit

These points were found after PR #358, when the lines were opened again for this file and in the
review of PR #363. Points 1 to 4 have two readers, except where a point says otherwise, and the
page states them. Point 5 is open.

1. **Morpheus copy attempts.** Neither stepper has the law of `SequentialCPM`, so the grade is
   Closest.
   - `edgelist` proposes only pairs of unlike neighbors. It makes `2 E / K` attempts, with `E`
     such pairs, counted at the start of the MCS, and `K` neighbors per site
     (`MO/core/edge_tracker.cpp:268-312`; `MO/core/cpm_sampler.cpp:301`). On a periodic lattice,
     this is the mean number of unlike pairs in one MCS of uniform attempts, for a fixed
     configuration. The number itself is not random, and `E` does not follow the copies within
     the MCS. The attribute is required (`MO/core/cpm_sampler.xsd:66`), and all 24 shipped
     example files that set it use `edgelist`.
   - `random` draws the source from `-1` to `L` on an axis that is not `noflux`
     (`MO/core/edge_tracker.h:71-84`, `:91-106`), because `getRandomUint` includes its maximum
     (`MO/core/random_functions.cpp:37-40`). On a periodic axis, `-1` and `L` pass
     `Lattice::inside` (`MO/core/lattice.h:313-318`) and wrap onto `L - 1` and `0`
     (`MO/core/cell_update.cpp:32-46`; `MO/core/lattice.h:169-196`). So a source site at a
     periodic edge is drawn 2 times as often as one in the interior, and a corner site 4 times
     in 2D. By arithmetic, on a periodic 100 × 100 lattice the 4.0 % of sites at the edge get
     7.7 % of the source draws. The review of PR #363 found this, and the author of this file
     confirmed it from the source.
   - `random` draws again if the target is not writable (`MO/core/edge_tracker.h:103`). It makes
     one attempt per site of the full lattice, also with a `Domain`
     (`MO/core/edge_tracker.h:86-89`; `MO/core/lattice_data_layer.h:103`). One reader only for
     the count with a `Domain`.
2. **Morpheus `scaling="compat-cc3d"`.** The code also accepts the name `classic`
   (`MO/core/cpm.cpp:322`), which the schema does not list (`MO/core/cpm_sampler.xsd:25-32`).
   The surface uses the order 1 neighborhood, and the contacts use the `ShapeSurface` one
   (`MO/core/cpm_shape_tracker.cpp:77-82`, `:294-297`, `:650-660`; `MO/core/cpm_sampler.h:51`;
   `MO/core/interaction_energy.cpp:157`). In PottsDynamics.jl, the surface reads the
   `@lattice` neighborhood and the contacts read `@neighborhoods contact`
   (`src/compile.jl:1255`, `:1394-1395`).
3. **Sites on a CC3D division plane.** By default, one random draw per division gives all of
   them to the child or all to the parent (`CC/steppables/Mitosis/MitosisSteppable.cpp:20`,
   `CC/steppables/Mitosis/MitosisSteppable.cpp:596-632`). `set_parent_child_position_flag`
   replaces the draw (`cc3d/core/PySteppables.py:2979-2994`): a negative flag gives them to the
   parent, and a positive one to the child. Three shipped demos set `-1`. In PottsDynamics.jl
   they stay with the parent (`CP/lifecycle.jl:812-815`).
4. **The neighbor order of CC3D's surface.** The `Surface` plugin sets the order of the tracker
   from its own `<NeighborOrder>`, if the tracker is not loaded yet
   (`CC/plugins/Surface/SurfacePlugin.cpp:23-33`). CC3D initializes the plugins in the order of
   the model file and skips one that is loaded (`CC/Simulator.cpp:670-678`). So a
   `SurfaceTracker` element after `Surface` has no effect at the start. One reader only for this
   last step.
5. **`src/codegen.jl:1725`.** The comment credits Morpheus with the rule that the medium never
   contributes to the temperature. Morpheus has one global temperature
   (`MO/core/cpm_sampler.cpp:97-99`).

## Limits

- The copy-attempt grades refer to `SequentialCPM`. `CheckerboardCPM` has another update order.
- Rows about tools (scans, `ParamSweep`, `Logger`, `Gnuplotter`) compare the purpose only.
- Weaker evidence: Reader 2 inspected the SBML, `CellType`, `Property`, `DiffEqn`, `ParamSweep`
  and `Logger` rows lightly.
- The CC3D Player is in another repository and was not read (`Anneal`, `Steps`).
- The effect of CC3D's closed-edge reads in `Connectivity` was not measured.
- CC3D's diffusion coefficients per type and its field boundary conditions were not compared.
