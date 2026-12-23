# [Experimental API](@id experimental-api)

The names on this page are experimental (D-397): each can change or be removed in any 0.x
release, without deprecation. A name on the [API](@ref api) page that is not listed here
is not experimental.

The docstring of each experimental name ends with this note:

!!! warning "Experimental"
    This name is experimental: it can change or be removed in any 0.x release, without
    deprecation. The Experimental API page of the Potts docs lists every experimental name.

Experimental is not the same as not exported. Some experimental names are exported, for
example the MakiePotts render-frame types; others are public and written qualified, for
example `Potts.hamiltonian`. The tables give the qualified name.

## The model language

These words of `@potts_model` are experimental. The manual marks each of them, or the term
it belongs to, as experimental.

| Word | What it is |
|:-- | :-- |
| `@schedule` | The order of one MCS ([`@schedule`](@ref manual-schedule)). Only `@schedule fields, sweep` is public; every other form is experimental. |
| `@create` | A rule that creates cells when a condition holds. |
| `@convert_sites` | A site conversion pass: single sites move from one cell to another, each with a probability. |
| `transfer` | In `@convert_sites`, moves an amount of a cell variable from `from` to `to`, once per entity and pass. |
| `created` | In a `@convert_sites` write, true for the conversion that made `to`. |
| `neighbors` | The fold domain of the cells that touch a cell. |
| `interfaces` | The energy domain of every pair of touching cells of two kinds. |
| `interface_links` | Reserved: every use is refused at build time (D-386). |
| `axis_distance` | In an `interfaces` term, the distance of a point from a cell's major axis. |
| `common_surface_area` | The shared interface of two cells. |
| `angles` | The energy domain of each chain member with both neighbors. |
| `minor_length`, `eccentricity`, `orientation`, `polar_moment` | Cell shape descriptors, from the cell's moment tensor. `major_length` is public. |
| `RandomSide`, `CanonicalSide` | The side of the division plane that the daughter takes. |

## Potts

| Name | What it is |
|:-- | :-- |
| `Potts.assign!` | Paint a site or a box with a cell. |
| `Potts.Bar` | A straight bar of `length` by `width` (Cartesian), a shape for `InsertUntil` and `Fibers`. |
| `Potts.Chains` | A layer of chains of cells, one chain along each polyline of `paths`, each chain cut into `segments` cells of equal arc length. |
| `Potts.core_lattice` | Convert a layout `LatticeSpec` into a CorePotts `Lattice`. |
| `Potts.count_contacts` | A contact fold, as `Potts.updates`, `Potts.hamiltonian` and `Potts.drives` print it. |
| `Potts.create` | The creation rule of `@create`, for models built without the macro. |
| `Potts.divide` | The division rule of `@divide`, for models built without the macro. |
| `Potts.drives` | Return the `@drive copy => expr` expressions of a model, in declaration order. |
| `Potts.Fibers` | A layer of straight fiber bundles at random positions and directions. |
| `Potts.field_inputs` | Return the current values of the CPM inputs of a model's fields. |
| `Potts.generated_code` | Return the code that Potts generates for model `sys`, as expressions. |
| `Potts.get_potts_entity` | Return the `potts_entity` metadata of `x`. |
| `Potts.hamiltonian` | Return the energy of a model as written. |
| `Potts.indomain` | Return whether a site lies on the lattice and inside its domain. |
| `Potts.inner` | Return the complete (flattened) ModelingToolkitBase `System` of a model. |
| `Potts.is_kind` | Return the test that a site's kind is `name`, for a binding of `Potts.couple`. |
| `Potts.isperiodic` | Return whether an axis of the layout lattice is periodic. |
| `Potts.KindClass` | A named set of cell kinds, declared in `@kinds` as `name = (kind, …)`. |
| `Potts.kindof` | Return the kind given to `new_cell!` for a cell. |
| `Potts.layer_rng` | Return the random stream of a randomized layout layer or initial-state builder. |
| `Potts.LayoutState` | The paint so far, handed to `Potts.paint!(op::LayoutState, l, lat)`. |
| `Potts.link!` | Record a link between two cells in the operating point that `layout` returns. |
| `Potts.ncells` | Return the number of cells allocated so far (the largest cell number). |
| `Potts.new_cell!` | Allocate the next cell, of `kind`, and return its cell number. |
| `Potts.owner` | Return the cell that owns a site in the paint so far. |
| `Potts.paint!` | Paint a layer into the layout state. |
| `Potts.points` | Return the Cartesian points of a point pattern. |
| `Potts.PottsEntity` | The metadata key `potts_entity`. |
| `Potts.PottsSweepSpec` | The lattice sweep of a Potts model as typed system metadata. |
| `Potts.record!` | Set the current leaf layer's row in the layout report. |
| `Potts.remove` | The removal rule of `@remove`, for models built without the macro. |
| `Potts.Rod` | A straight rod of `n` segments, each `length` long and `width` wide, a shape for `InsertUntil`. |
| `Potts.set_column!` | Record a per-cell value in a column of the operating point that `layout` returns. |
| `Potts.transition` | The transition rule of `@transition`, for models built without the macro. |
| `Potts.updates` | Return the update rules of a model as written. |

## CorePotts

`major_length` in a model is public; the CorePotts function `CorePotts.major_length` that
it calls is experimental, as are the other CorePotts shape functions.

| Name | What it is |
|:-- | :-- |
| `CorePotts.AbstractFrameWriter` | The supertype of the destinations that `FrameWritingCallback` writes frames to. |
| `CorePotts.AbstractNeighborhoodMean` | The supertype of the folds of `neighborhood_mean`. |
| `CorePotts.AlongMajorAxis` | A division plane functor that divides along the cell's long axis. |
| `CorePotts.AlongMinorAxis` | A division plane functor that divides across the cell's long axis. |
| `CorePotts.ArithmeticMean` | The arithmetic mean, a fold of `neighborhood_mean`. |
| `CorePotts.CanonicalSide` | The division side that a plane's normal fixes. |
| `CorePotts.cell_shape` | Return CompuCell3D's shape descriptors of a cell, from the eigenvalues of its covariance. |
| `CorePotts.CellPhase` | A phase that runs a function for every cell slot, in parallel. |
| `CorePotts.CellReduce` | Construct a phase that reduces a site function over every cell's sites. |
| `CorePotts.centroid` | Return the centroid of a cell in lattice coordinates. |
| `CorePotts.centroid_distance` | Return the minimum-image distance between the centroids of two cells. |
| `CorePotts.centroid_separation` | Return the minimum-image vector between the centroids of two cells. |
| `CorePotts.cluster_of` | Return the cluster of a cell. |
| `CorePotts.ContactPhase` | Construct a phase that rebuilds the contact table on the device. |
| `CorePotts.CopyPhase` | A phase that copies one state array into another, to publish a double-buffered result. |
| `CorePotts.count_neighbors` | Return the weighted count of the neighbors of a site that meet a predicate. |
| `CorePotts.covariance` | Return the covariance of the site coordinates of a cell. |
| `CorePotts.CPMFunction` | The model, as plain Julia functions. |
| `CorePotts.eccentricity` | Return the eccentricity of a cell. |
| `CorePotts.eccentricity_after` | Return the eccentricity of a cell if a site is added or removed, without changing the trackers. |
| `CorePotts.embed` | Map a vector in lattice coordinates to Cartesian coordinates. |
| `CorePotts.EnsembleBatched` | A SciML ensemble algorithm that runs the trajectories of a `CheckerboardCPM` ensemble on a device as one batch. |
| `CorePotts.FieldPhase` | Construct a phase that steps a group of fields with algorithm `alg` over one MCS. |
| `CorePotts.Footprint` | The lattice distances that a model's copy-step functions read and write. |
| `CorePotts.frozen_sites` | Return the frozen-site mask of state `u` for problem `prob`. |
| `CorePotts.GeometricMean` | The geometric mean, a fold of `neighborhood_mean`. |
| `CorePotts.HistoryFill` | A phase that writes the current value of each new cell into every slot of its ring `st.history.name`. |
| `CorePotts.HistoryPush` | A phase that pushes the current value of a state array into the ring buffer `st.history.name`. |
| `CorePotts.HostPhase` | Construct a phase that calls a function on host copies every `every` MCS. |
| `CorePotts.initial_state` | Build a host `CPMState` from a site array and the kinds of its cells. |
| `CorePotts.is_boundary_site` | Return `true` if a neighbor of a site has another owner. |
| `CorePotts.Lifecycle` | Construct the lifecycle of a model. |
| `CorePotts.LifecyclePhase` | The lifecycle, as an entry of an MCS order (`Phases(; mcs)`). |
| `CorePotts.local_components` | Count the pieces that the losing cell's sites around the target would form after the copy. |
| `CorePotts.locally_connected` | Return `true` if the losing cell stays one local piece. |
| `CorePotts.Log1pGeometricMean` | The fold `exp(mean(log1p(max(x, 0)))) − 1` of `neighborhood_mean`. |
| `CorePotts.major_length` | Return the major length of a cell. |
| `CorePotts.major_length_after` | Return the major length of a cell if a site is added or removed, without changing the trackers. |
| `CorePotts.menger_curvature` | Return the curvature of the circle through three points. |
| `CorePotts.minor_length` | Return the minor length of a cell. |
| `CorePotts.minor_length_after` | Return the minor length of a cell if a site is added or removed, without changing the trackers. |
| `CorePotts.ModelPhase` | A phase that runs a function once, as a single work item. |
| `CorePotts.neighborhood_mean` | Compute the mean of a site variable over a site and its neighbors that one cell owns. |
| `CorePotts.nsites` | Return the number of sites of a lattice. |
| `CorePotts.OnIndices` | Wrap a domain predicate or a relation weight so that it receives lattice coordinates. |
| `CorePotts.open_frames!` | Start a new set of frames in `writer`. |
| `CorePotts.orientation` | Return the angle of the major axis of a cell to the x axis, in radians. |
| `CorePotts.orientation_after` | Return the orientation of a cell if a site is added or removed, without changing the trackers. |
| `CorePotts.Phases` | The synchronous phases of every MCS, and the order that `step!` runs them in. |
| `CorePotts.pivot_angle` | Return the angle at `q` between the directions to `p` and to `n`. |
| `CorePotts.polar_moment` | Return the polar moment of a cell. |
| `CorePotts.polar_moment_after` | Return the polar moment of a cell if a site is added or removed, without changing the trackers. |
| `CorePotts.principal_moments` | Return the eigenvalues of a symmetric 2 × 2 or 3 × 3 matrix, in descending order. |
| `CorePotts.Proposal` | One copy attempt. |
| `CorePotts.RandomSide` | A division side drawn at random. |
| `CorePotts.refresh_frozen!` | Recompute the frozen-site mask from the integrator's current state. |
| `CorePotts.relation` | Resolve a relation specification into its offsets on a lattice. |
| `CorePotts.Repeat` | An entry of an MCS order that runs its entries `n` times in one MCS. |
| `CorePotts.ring_arcs` | Count the pieces of the losing cell's sites on the target's neighbor shell. |
| `CorePotts.ring_cells` | Count the distinct cells on the target's neighbor shell, the medium excluded. |
| `CorePotts.ring_medium` | Count the medium sites on the target's neighbor shell. |
| `CorePotts.same_cluster` | Return `true` if two cells are in the same cluster. |
| `CorePotts.SidedPlane` | A division plane functor that also fixes the daughter's side. |
| `CorePotts.SiteMin` | Declare a site minimum to the `Lifecycle`. |
| `CorePotts.SitePhase` | A phase that runs a function for every site in the domain, in parallel. |
| `CorePotts.SiteSum` | Declare a site sum to the `Lifecycle`. |
| `CorePotts.StateIndex` | A SymbolicIndexingInterface index of a named state array. |
| `CorePotts.Stencil` | A relation with explicit offsets. |
| `CorePotts.SweepPhase` | The copy sweep, as an entry of an MCS order (`Phases(; mcs)`). |
| `CorePotts.Weighted` | A relation with a weight on each offset. |
| `CorePotts.write_frame!` | Append the frame `u`, saved at MCS `t`, to `writer`. |

## Fields (LatticePDE and LatticeFields)

A name that Potts also re-exports has one row, with the Potts name in parentheses.

| Name | What it is |
|:-- | :-- |
| `LatticeFields.Exec.kernel_argument_bytes` | The kernel-argument budget of a backend, in bytes. |
| `LatticeFields.isfatal` (also `CorePotts.isfatal`) | True for the fatal runtime exceptions that are always rethrown. |
| `LatticePDE.AbstractAdvectionScheme` | The supertype of the discretization schemes of an `Advect` term. |
| `LatticePDE.check_vocabulary` | Check the system against the LatticePDE surface. |
| `LatticePDE.CompiledField` | The lowered field system, made by `symbolic_discretize`. |
| `LatticePDE.derivation` | The computed parameters of a field system and how they derive from the others. |
| `LatticePDE.ExplicitMap` (also `Potts.ExplicitMap`) | The field algorithm of discrete maps `Shift(t, 1)(c) ~ rhs`. |
| `LatticePDE.field_jacobian_sparsity` | The sparsity pattern of the Jacobian `∂f/∂u` of the right side of `prob`, read off its IR. |
| `LatticePDE.get_lattice_input_name` | The `lattice_input_name` metadata of the input `x`, or of its operation. |
| `LatticePDE.get_lattice_level` | The `lattice_level` metadata of the symbolic variable `x`. |
| `LatticePDE.get_lattice_placement` | The `lattice_placement` metadata of the symbolic variable `x`. |
| `LatticePDE.get_lattice_spacing` | The `lattice_spacing` metadata of the parameter `x`. |
| `LatticePDE.get_lattice_storage` | The `lattice_storage` metadata of the symbolic variable `x`. |
| `LatticePDE.LatticeBlockSolve` (also `Potts.LatticeBlockSolve`) | The block-diagonal preconditioner of a `LatticeGMRES` solve. |
| `LatticePDE.LatticeInputName` | Metadata key `lattice_input_name`. |
| `LatticePDE.LatticeLevel` | Metadata key `lattice_level`. |
| `LatticePDE.LatticeNewton` (also `Potts.LatticeNewton`) | The nonlinear solver of the implicit field algorithms. |
| `LatticePDE.LatticePlacement` | Metadata key `lattice_placement`. |
| `LatticePDE.LatticeSpacing` | Metadata key `lattice_spacing`. |
| `LatticePDE.LatticeStorage` | Metadata key `lattice_storage`. |
| `LatticePDE.linearity` | The class of each additive term of a right side with respect to a field. |
| `LatticePDE.parse_bcs` | Classify every boundary condition of a system. |
| `LatticePDE.pdesystem` (also `Potts.Fields.pdesystem`) | A plain ModelingToolkit `PDESystem` of equations and conditions. |
| `LatticePDE.stability_bound` | The `StabilityBound` of the rate fields of `cf`. |
| `LatticePDE.steady_fields` (also `Potts.steady_fields`) | The state fields written as steady rows `0 ~ rhs`, which `QuasiSteady` solves. |
| `LatticePDE.symbolic_discretize` | Lower `pdesys` to a `CompiledField`. |
| `LatticePDE.VCycle` (also `Potts.VCycle`) | A multigrid V-cycle with Chebyshev smoothing steps. |
| `LatticePDE.vocabulary_issues` | The refusals of the LatticePDE surface, one message per offending term, empty when the system is clean. |

## MakiePotts

The render-frame types stay exported: `PottsRenderFrame`, `RenderOwner`, `CellSite`,
`MediumSite`, `ObstacleSite`, `RenderCellIdentity`, `RenderCellMetadata` and
`RenderGeometry`.

| Name | What it is |
|:-- | :-- |
| `MakiePotts.CellSite` | A lattice site owned by a cell (a `RenderOwner` kind). |
| `MakiePotts.explore_potts` | Return an explorer of 2D render frames. |
| `MakiePotts.field_frames` | Return the saves of one field of a lattice field solution. |
| `MakiePotts.FieldFrames` | The saves of one field of a lattice field solution, as `fieldplot` reads them. |
| `MakiePotts.inspection_label` | Return the `DataInspector` text of one site of a 2D render frame. |
| `MakiePotts.MediumSite` | A mutable lattice site owned by a medium domain (a `RenderOwner` kind). |
| `MakiePotts.ObstacleSite` | An immutable lattice site owned by a medium domain (a `RenderOwner` kind). |
| `MakiePotts.potts_theme` | Return a Makie theme that sets the `pottsplot` colors. |
| `MakiePotts.pottsboundaries` | Draw the boundaries between sites of different owners in a 2D render frame. |
| `MakiePotts.PottsBoundaries` | The Makie plot type of `pottsboundaries`. |
| `MakiePotts.pottsboundaries!` | Add a `pottsboundaries` plot to an existing axis or scene. |
| `MakiePotts.PottsExplorer` | A figure for browsing render frames. |
| `MakiePotts.PottsRenderFrame` | A checked snapshot of one Potts frame, ready to plot. |
| `MakiePotts.pottsvolume` | Draw a 3D render frame as a volume. |
| `MakiePotts.PottsVolume` | The Makie plot type of `pottsvolume`. |
| `MakiePotts.pottsvolume!` | Add a `pottsvolume` plot to an existing scene. |
| `MakiePotts.RenderCellIdentity` | The identity of one cell. |
| `MakiePotts.RenderCellMetadata` | The metadata of one live cell in a frame. |
| `MakiePotts.RenderGeometry` | The physical geometry of a 2D or 3D ownership array. |
| `MakiePotts.RenderOwner` | The owner of one rendered lattice site. |

## PottsModels

| Name | What it is |
|:-- | :-- |
| `PottsModels.akeeb_contacts` | Return the adhesion table of `AkeebInvasion` for a leader–follower energy. |
| `PottsModels.akeeb_observables` | Return the invasion metrics of one state, as the authors' analysis code computes them. |
| `PottsModels.akeeb_phenotype` | Return the invasion phenotype of one measured state, by the authors' area-equality classifier. |
| `PottsModels.Analysis.central_moment` | Return the `m`-th central moment of the values `x` (Jiang et al. 1999). |
| `PottsModels.Analysis.contact_changes` | Return the contacts that changed between two neighbor lists. |
| `PottsModels.Analysis.furth_exponent` | Return the log-log slope of the modified Fürth mean squared displacement (Thomas et al.). |
| `PottsModels.Analysis.max_slope_interval` | Return the time of the steepest log-log slope of an MSD curve, and that slope. |
| `PottsModels.Analysis.mean_t1` | Return the average number of T1 events per bubble per unit shear (Jiang et al. 1999). |
| `PottsModels.Analysis.mean_velocity` | Return the mean velocities of a track over an interval, at every start that has a later sample. |
| `PottsModels.Analysis.merge_peaks` | Return sorted peak positions, with close peaks merged. |
| `PottsModels.Analysis.near_edge` | Return whether a site of a cell lies within a margin of the lattice edge. |
| `PottsModels.Analysis.optimal_interval` | Return the interval that maximizes `PottsModels.Analysis.furth_exponent`, and that maximum. |
| `PottsModels.Analysis.polarization_statistics` | Return the polarization statistics of Thomas et al. |
| `PottsModels.Analysis.power_spectrum` | Return the power spectrum of an energy series (Jiang et al. 1999). |
| `PottsModels.Analysis.side_counts` | Return the number of sides of each bubble. |
| `PottsModels.Analysis.spectral_exponent` | Return the exponent α of a power law S ∝ f^−α. |
| `PottsModels.Analysis.stored_energy` | Return the stored energy φ of a foam (Jiang et al. 1999). |
| `PottsModels.Analysis.t1_events` | Return the T1 events between two consecutive neighbor lists. |
| `PottsModels.Analysis.topology_distribution` | Return the topology distribution ρ(n) of a foam (Jiang et al. 1999). |
| `PottsModels.Analysis.topology_moments` | Return ⟨n⟩, μ2(n), ⟨a⟩ and μ2(a) of a foam (Jiang et al. 1999). |
| `PottsModels.Analysis.yield_strain` | Return the strain at which the first T1 avalanches occur (Jiang et al. 1999). |
| `PottsModels.edge_guard` | Return a callback that guards a run on a finite lattice that stands for an unbounded domain. |
| `PottsModels.openvt_chain` | Return an initial chain of `PottsModels.OpenVTChain`, placed as in the benchmark's Morpheus models. |
| `PottsModels.openvt_filename` | Return the file name that the OpenVT benchmark expects for a format. |
| `PottsModels.openvt_frame` | Return the per-cell rows of the OpenVT time-series output (O1) for a save. |
| `PottsModels.openvt_inhibition_code` | Return the OpenVT inhibition code of one cell. |
| `PottsModels.openvt_inhibition_fractions` | Return the shares of the OpenVT inhibition codes among the cells of one save. |
| `PottsModels.openvt_metrics` | Return the OpenVT monolayer metrics of one saved colony, as the consortium's `metrics.cpp` computes them. |
| `PottsModels.openvt_metrics_line` | Return the line that `metrics.cpp` prints for the OpenVT metrics. |
| `PottsModels.openvt_neighbor_histogram` | Return the neighbor-number distribution that `metrics.cpp` writes. |
| `PottsModels.openvt_release` | Return a callback that releases the compressed cells of `OpenVTChain`. |
| `PottsModels.openvt_snapshot` | Return the per-cell rows of the OpenVT snapshot output (O2) for a save. |
| `PottsModels.OpenVTChain` | The mechanical calibration of the OpenVT monolayer benchmark. |
| `PottsModels.read_openvt` | Read an OpenVT benchmark file and return its columns as vectors. |
| `PottsModels.spring_dashpot_width` | Return the width of the overdamped spring–dashpot chain that the OpenVT calibration compares with. |
| `PottsModels.stop_at_cells` | Return a callback that ends a run when the colony reaches `n` cells. |
| `PottsModels.write_openvt` | Write data as an OpenVT benchmark file. |
