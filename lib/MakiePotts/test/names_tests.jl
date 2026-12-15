# The public names of MakiePotts: exported and public names are ASCII, the old names of the
# conformance renames stay removed, and no export clashes with Makie or a package a user
# loads beside ours. The checks are the shared ones of the Potts tests
# (test/shared/names_checks.jl).

@testsetup module MP_names
using MakiePotts
include(joinpath(@__DIR__, "..", "..", "..", "test", "shared", "names_checks.jl"))
end

@testitem "MakiePotts: the Experimental API page and the experimental notes agree" setup = [
    MP_names,
] tags = [:makiepotts, :core] begin
    using .MP_names: MakiePotts
    include(joinpath(@__DIR__, "..", "..", "..", "test", "shared", "experimental_checks.jl"))
    @testset "MakiePotts: the Experimental API page and the experimental notes agree" begin
        listed = Set(
            experimental_binding(Dict(:MakiePotts => MakiePotts), q)
                for q in experimental_rows()["MakiePotts"]
        )
        @test !(nothing in listed)  # a row of another package is a typo
        @test length(listed) >= 10
        for b in listed
            @test (b, isdefined(b.mod, b.var) && has_docstring(b)) == (b, true)
            @test (b, has_experimental_note(b)) == (b, true)
        end
        for b in noted_bindings(own_modules(MakiePotts))
            @test (b, b in listed) == (b, true)
        end
    end
end

@testitem "MakiePotts: public names" setup = [MP_names] tags = [:makiepotts, :core] begin
    using .MP_names: MakiePotts, CLASH_PACKAGES, manifest_package, export_clashes,
        non_ascii_names
    @testset "MakiePotts: public names" begin
        @test non_ascii_names(MakiePotts) == Symbol[]
        for n in (:channel, :encode, :CellTypeEncoding)
            @test !isdefined(MakiePotts, n) ||
                (println("MakiePotts.", n, " is still defined"); false)
        end
        @test Base.ispublic(MakiePotts, :frame_channel) &&
            Base.ispublic(MakiePotts, :encode_frame)
        # D-395 N13: the glossary's *kind*
        @test Base.isexported(MakiePotts, :KindEncoding)
        @test fieldnames(MakiePotts.RenderCellMetadata) == (:identity, :kind, :label)
        @test MakiePotts.KindEncoding().label == "Kind"
        @test Base.ispublic(MakiePotts, :LegendEntry) &&
            !Base.isexported(MakiePotts, :LegendEntry)
        others = [manifest_package(p) for p in [CLASH_PACKAGES; "Makie"; "CairoMakie"]]
        @test export_clashes(MakiePotts, others) == Pair{Symbol, Symbol}[]
    end
end

@testitem "MakiePotts: the v0.5 export split" setup = [MP_names] tags = [
    :makiepotts, :core,
] begin
    using .MP_names: MakiePotts
    @testset "MakiePotts: the v0.5 export split" begin
        # D-397 (audit row N27): the frame-protocol, channel and encoding internals leave
        # `export` and stay public, so a custom backend or encoding names them qualified
        internal = (
            :AbstractPottsRenderFrame, :RenderOwnerKind, :RenderProvenance, :frame_mcs,
            :owner_at, :cell_metadata, :available_channels, :frame_channel,
            :frame_provenance, :RenderFrameConformance, :render_frame_conformance,
            :assert_render_frame_conformance, :AbstractRenderExtent, :FullDomain,
            :AbstractRenderChannelScope, :SiteChannelScope, :CellChannelScope,
            :MediumChannelScope, :RenderChannelKey, :CellChannelKey, :MediumChannelKey,
            :AbstractPottsEncoding, :EncodingKind, :CategoricalEncoding,
            :ContinuousEncoding, :encoding_kind, :required_channels, :encoding_label,
            :encode_frame, :EncodedPottsFrame, :legend_entries,
        )
        @test length(internal) == 31
        user = Module()
        Core.eval(user, :(using MakiePotts))
        for n in internal
            @test (
                Base.ispublic(MakiePotts, n) && !Base.isexported(MakiePotts, n) &&
                    !isdefined(user, n)
            ) || (println("MakiePotts.", n, " is still exported or not public"); false)
        end
        # the render-frame types of the "draw a frame without Potts" path stay exported
        # (experimental, D-397)
        for n in (
                :PottsRenderFrame, :RenderOwner, :RenderCellMetadata, :RenderCellIdentity,
                :RenderGeometry, :MediumSite, :CellSite, :ObstacleSite,
            )
            @test Base.isexported(MakiePotts, n) && isdefined(user, n)
        end
        # the whole export list: a name added to or dropped from `export` shows here
        exported = (
            :PottsRenderFrame, :RenderOwner, :CellSite, :MediumSite, :ObstacleSite,
            :RenderCellIdentity, :RenderCellMetadata, :RenderGeometry, :frame_size,
            :frame_geometry, :OrthogonalSlice, :RenderChannel, :SiteChannelKey,
            :RenderRequest, :renderframe, :renderframes, :KindEncoding,
            :CellIdentityEncoding, :ChannelEncoding, :PottsPlot, :pottsplot, :pottsplot!,
            :PottsBoundaries, :pottsboundaries, :pottsboundaries!, :PottsVolume,
            :pottsvolume, :pottsvolume!, :potts_theme, :potts_legend, :inspection_label,
            :record_potts, :PottsExplorer, :explore_potts, :FieldPlot, :fieldplot,
            :fieldplot!, :record_field,
        )
        @test length(exported) == 38
        isexp(n) = n !== :MakiePotts && Base.isexported(MakiePotts, n)
        @test Set(filter(isexp, names(MakiePotts))) == Set(exported)
    end
end
