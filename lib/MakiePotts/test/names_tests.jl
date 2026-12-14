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
        @test Base.isexported(MakiePotts, :frame_channel) &&
            Base.isexported(MakiePotts, :encode_frame)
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
