# The index math of the conversion pass and the floods at real site
# indices above 2³¹ − 1 and 2³². The forced-width tests run on small lattices, where a
# reintroduced `% Int32` or `Int32(r)` cannot show; here the kernel bodies run on a 2³²- or
# 2³³-site lattice whose site arrays are sparse (only the touched entries are stored).

@testsetup module CP_site_index_math
using Test, CorePotts, StaticArrays, Statistics, Random
using SciMLBase: SciMLBase, ReturnCode, remake
using CorePotts: RNGKey, draw, uniform, bounded, stream_id, cell_entity, coordinates,
    linear_index, shift
using CorePotts: FloodScratch, GlobalExact, GlobalBoard, GlobalSearch, global_keeps,
    GLOBAL_REFUSED, Proposal

struct SparseSites{T} <: AbstractVector{T}
    n::Int
    d::Dict{Int, T}
    default::T
end
function sparse_sites(::Type{T}, n, pairs...) where {T}
    return SparseSites{T}(
        n, Dict{Int, T}(pairs...),
        zero(T)
    )
end
Base.size(a::SparseSites) = (a.n,)
Base.IndexStyle(::Type{<:SparseSites}) = IndexLinear()
Base.getindex(a::SparseSites, i::Int) = get(a.d, i, a.default)
Base.setindex!(a::SparseSites, v, i::Int) = (a.d[i] = v; a)
include("shared/export_all.jl")
end

@testitem "site index math above 2³¹ − 1 and 2³² sites" setup = [
    CP_site_index_math,
] tags = [
    :corepotts, :site_index_math,
] begin
    @testset "site index math above 2³¹ − 1 and 2³² sites" begin
        @testset "@convert: the lowest converted site and `created`" begin
            lat = Lattice((2^16, 2^17))                      # 2³³ sites, no mask
            n = nsites(lat)
            # i2 ≡ lo (mod 2³²): an Int32 index wraps onto it
            lo, i1, i2 = 10, 2^31 + 10, 2^32 + 10
            # cell 1 is entity 1, converting into slot 2, allocated this pass (`new`)
            function pass(sites)
                st = (;
                    ownership = sparse_sites(Int32, n, (i => Int32(1) for i in sites)...),
                )
                sc = (;
                    src = Int32[1, 0], to = Int32[2, 0], from = Int32[1, 0],
                    new = Int32[1, 0], n = Int32[0, 0],
                    first = fill(typemax(Int64), 2), flag = zeros(Int64, 4),
                    site = sparse_sites(Int32, n),
                )
                ctx = (; lattice = lat)
                for i in sites
                    CorePotts._cv_decide_body!(
                        i, (st, p, ctx, key, mcs, i, c, t) -> true,
                        st, nothing, ctx, nothing, 0, sc, Int32(0)
                    )
                end
                created = Int[]
                function w!(st, p, ctx, key, mcs, i, f, t, c, acc)
                    c && push!(created, i)
                    return nothing
                end
                for i in sites
                    CorePotts._cv_writes_body!(
                        i, w!, st, nothing, ctx, nothing, 0, sc, nothing
                    )
                end
                return sc.first[1], created, sc.flag[CorePotts._FLAG_CONVERTED]
            end
            # the lowest is exact above 2³¹ − 1
            @test pass([i2, i1]) == (i1, [i1], 2)
            # one `created`, not also at the wrapped i2
            @test pass([i2, lo]) == (lo, [lo], 2)
            @test pass([i1, i2, lo]) == (lo, [lo], 3)
        end

        @testset "convert pipeline: the lowest converted site and `created`" begin
            # the pipeline's site hooks: decide, the low word's pass, the writes
            lat = Lattice((2^16, 2^17))                      # 2³³ sites, no mask
            n = nsites(lat)
            lo, i1, i2 = 10, 2^31 + 10, 2^32 + 10            # i2 ≡ lo (mod 2³²)
            c = Int32(1)
            # cell 1 converts into its own slot (`tgt` 0, so `created`), as kind 2
            function pass(sites)
                created = Int[]
                function w!(st, p, ctx, key, mcs, i, c, t, new, acc)
                    new && push!(created, i)
                    return nothing
                end
                cv = (;
                    tgt = Int32[0, 0], to = Int32[2, 0], events = Int32[2, 0], pc = nothing,
                    cnt = CorePotts._sum_zeros(CorePotts.CPU(), Int64, 2),
                    low = CorePotts._key_fill(CorePotts.CPU(), typemax(Int64), 2),
                )
                a = (;
                    cv, lat, decide = (st, p, ctx, key, mcs, i, c, t) -> true,
                    st = (; ownership = sparse_sites(Int32, n, (i => c for i in sites)...)),
                    p = nothing, ctx = (; lattice = lat), key = nothing, mcs = 0,
                    mark = sparse_sites(Int32, n), flag = zeros(Int64, 4), writes! = w!,
                )
                for i in sites
                    CorePotts._cv_decide!(a, i, nothing, c, c, nothing)
                end
                for i in sites
                    CorePotts._cv_low!(a, i, nothing, c, c, nothing)
                end
                for i in sites
                    CorePotts._cv_write_site!(a, i, c, nothing)
                end
                return a.cv.low[1], created, a.flag[CorePotts._FLAG_CONVERTED],
                    a.cv.cnt[1]
            end
            # the lowest is exact above 2³¹ − 1
            @test pass([i2, i1]) == (i1, [i1], 2, 2)
            # one `created`, not also at the wrapped i2
            @test pass([i2, lo]) == (lo, [lo], 2, 2)
            @test pass([i1, i2, lo]) == (lo, [lo], 3, 3)
        end

        @testset "the site index type at 2³¹ − 1 sites" begin
            m = Int(typemax(Int32))
            @test CorePotts.site_index_type(m - 1) === Int32
            @test CorePotts.site_index_type(m) === Int64
            @test CorePotts.site_index_type(m + 1) === Int64
            # every site index and the count of every site fit, and so does one past the
            # last site (an exclusive end)
            for k in (m - 2, m - 1, m, m + 1, 2^33)
                @test k + 1 <= typemax(CorePotts.site_index_type(k))
            end
            # the walk's sums saturate in their type and do not wrap
            @test CorePotts._sat_add(typemax(Int64) - 1, Int32(5)) === typemax(Int64)
            @test CorePotts._sat_add(typemin(Int64) + 1, Int32(-5)) === typemin(Int64)
            @test CorePotts._sat_add(Int64(m), Int32(1)) === Int64(m) + 1
            @test CorePotts._sat_add(typemax(Int32) - Int32(1), Int32(5)) ===
                typemax(Int32)
            @test CorePotts._add((Int64(m), Int64(2)), (Int32(1), Int32(3))) ===
                (Int64(m) + 1, Int64(5))
        end

        @testset "floods: the exact flood and the window's search" begin
            lat = Lattice((2^16, 2^16); boundary = Closed())  # 2³² sites
            n = nsites(lat)
            y = 40_000                                        # sites ≈ 2.6·10⁹ > 2³¹ − 1
            a, b, c = (CorePotts.linear_index(lat, (x, y)) for x in 100:102)
            @test a > typemax(Int32)
            σ = sparse_sites(Int32, n, a => Int32(1), b => Int32(1), c => Int32(1))
            function scratch(T)
                return FloodScratch(
                    sparse_sites(UInt32, n), sparse_sites(T, n),
                    UInt32[0], nothing
                )
            end
            # the exact flood reaches the three sites; with an Int32 stack it cannot store
            # them
            for (T, ok) in ((Int64, true), (Int32, false))
                fl = scratch(T)
                S = CorePotts._stamps!(fl, UInt32(2))
                fl.mark[a] = S
                function flood()
                    return CorePotts._flood!(
                        σ, lat, fl, a, Int32(1), 0, S, Val(false), 0, 0
                    )[1]
                end
                # negative control
                ok ? (@test flood() == 3) : (@test_throws InexactError flood())
            end
            # removing the middle site splits the cell: refused, exactly and in the window
            prop = Proposal(
                b, CorePotts.linear_index(lat, (101, y + 1)),
                (101, y), 1, Int32(1), Int32(0)
            )
            cap = Val(CorePotts._box_size(lat, 2))
            for mode in (GlobalExact(), GlobalBoard())
                ctx = (; lattice = lat, flood = scratch(Int64), global_mode = mode)
                @test global_keeps(σ, ctx, prop, Val(false), Val(2), cap, GlobalSearch()) ==
                    GLOBAL_REFUSED
            end
        end
    end
end
