"""
Native Makie recipes and explicit, visualization-neutral render contracts for
Potts solutions.
"""
module MakiePotts

using CorePotts: CorePotts, isfatal
using LatticeFields.Problems: FieldSolution, LatticeSolution, field_series, site_centers
using Makie: Makie
using PrecompileTools: PrecompileTools

include("errors.jl")
include("requests.jl")
include("frames.jl")
include("encodings.jl")
include("potts_saved_state.jl")
include("recipes.jl")
include("inspection.jl")
include("recording.jl")
include("fields.jl")
include("explorer.jl")
include("precompile.jl")

export PottsRenderFrame
export RenderOwner, CellSite, MediumSite, ObstacleSite
export RenderCellIdentity, RenderCellMetadata, RenderGeometry
export frame_size, frame_geometry

export OrthogonalSlice
export RenderChannel, SiteChannelKey
export RenderRequest, renderframe, renderframes

export KindEncoding, CellIdentityEncoding, ChannelEncoding

# Public but not exported (D-397, audit row N27): the render-frame interface for other
# frame types (the abstract types, accessors and conformance checks), the channel scopes,
# the cell and medium channel keys, and the encoding interface that `pottsplot` calls. Write
# them qualified (`MakiePotts.encode_frame`) or import them.
public AbstractPottsRenderFrame, RenderOwnerKind, RenderProvenance, frame_mcs, owner_at,
    cell_metadata, available_channels, frame_channel, frame_provenance,
    RenderFrameConformance, render_frame_conformance, assert_render_frame_conformance
public AbstractRenderExtent, FullDomain, AbstractRenderChannelScope, SiteChannelScope,
    CellChannelScope, MediumChannelScope, RenderChannelKey, CellChannelKey, MediumChannelKey
public AbstractPottsEncoding, EncodingKind, CategoricalEncoding, ContinuousEncoding,
    encoding_kind, required_channels, encoding_label, encode_frame, EncodedPottsFrame,
    legend_entries
# `LegendEntry` clashes with Makie's: public only
public LegendEntry, RecordingError

export PottsPlot, pottsplot, pottsplot!
export PottsBoundaries, pottsboundaries, pottsboundaries!
export PottsVolume, pottsvolume, pottsvolume!
export potts_theme, potts_legend
export inspection_label, record_potts

export PottsExplorer, explore_potts

export FieldPlot, fieldplot, fieldplot!, record_field
public FieldFrames, field_frames

end
