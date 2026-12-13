# A staggered `Tiling` (P6.4d, D-087, D-396): `stagger = (s, 0)` shifts the odd rows along
# x by `s`, `partial = :wrap` wraps the boxes around a periodic axis; a brick wall.

@testsetup module StaggerSetup
using Potts, Test
using Potts.Layouts

_op(op, key) = only(last(p) for p in op if isequal(first(p), key))
_σ(l, lat) = _op(layout(l, lat), ownership)

# The brick wall of boxes `size`, `spacing` apart, odd rows (y) shifted by `s` along x and
# wrapped around x; ids along each row, rows from y = 1. Painted box by box (independent
# of `Tiling`).
function brick(dims, size, s; spacing = (0, 0))
    σ = zeros(Int32, dims)
    step = size .+ spacing
    nx, ny = dims[1] ÷ step[1], dims[2] ÷ step[2]
    id = 0
    for r in 0:(ny - 1), k in 0:(nx - 1)
        id += 1
        x0 = 1 + k * step[1] + (isodd(r) ? s : 0)
        y0 = 1 + r * step[2]
        for dx in 0:(size[1] - 1), dy in 0:(size[2] - 1)
            σ[mod1(x0 + dx, dims[1]), y0 + dy] = id
        end
    end
    return σ
end

# The same wall turned: odd columns (x) shifted by `s` along y and wrapped around y; ids in
# column-major order of the grid indices (x index fastest).
function brick_y(dims, size, s)
    σ = zeros(Int32, dims)
    nx, ny = dims[1] ÷ size[1], dims[2] ÷ size[2]
    id = 0
    for j in 0:(ny - 1), i in 0:(nx - 1)
        id += 1
        x0 = 1 + i * size[1]
        y0 = 1 + j * size[2] + (isodd(i) ? s : 0)
        for dx in 0:(size[1] - 1), dy in 0:(size[2] - 1)
            σ[x0 + dx, mod1(y0 + dy, dims[2])] = id
        end
    end
    return σ
end

xper(dims) = Lattice(dims; boundary = (Periodic(), Closed()))
yper(dims) = Lattice(dims; boundary = (Closed(), Periodic()))
closed(dims) = Lattice(dims; boundary = Closed())
include(joinpath(@__DIR__, "shared", "export_visible.jl"))
end

@testitem "staggered Tiling: the brick wall, ids included" setup = [StaggerSetup] tags = [
    :potts, :layouts,
] begin
    # the foam's start (Jiang et al. 1999): 256 bubbles of 16², and a small wall
    for (dims, side) in (((256, 256), 16), ((32, 32), 8), ((24, 16), 4))
        l = Tiling(
            (side, side); stagger = (side ÷ 2, 0), partial = :wrap, kinds = [:bubble]
        )
        op = layout(l, xper(dims))
        @test _op(op, ownership) == brick(dims, (side, side), side ÷ 2)
        @test all(==(:bubble), _op(op, kind))
    end
    # spacing is kept across the seam; every box is whole
    dims, size, sp = (30, 12), (4, 3), (1, 1)
    l = Tiling(size; spacing = sp, stagger = (2, 0), partial = :wrap, kinds = [:a])
    σ = _σ(l, xper(dims))
    @test σ == brick(dims, size, 2; spacing = sp)
    n = maximum(σ)
    @test n == prod(dims .÷ (size .+ sp))
    @test all(c -> count(==(c), σ) == prod(size), 1:n)
    # no two cells touch along x, through the seam too
    @test all(
        σ[x, y] == 0 || σ[mod1(x + 1, dims[1]), y] in (0, σ[x, y])
            for x in 1:dims[1], y in 1:dims[2]
    )
    # the columns: `stagger = (0, s)` shifts the odd x columns along y
    l = Tiling((4, 4); stagger = (0, 2), partial = :wrap, kinds = [:a])
    @test _σ(l, yper((16, 24))) == brick_y((16, 24), (4, 4), 2)
end

@testitem "staggered Tiling: shifted rows under :skip and :clip" setup = [
    StaggerSetup,
] tags = [:potts, :layouts] begin
    # 10 × 8, boxes 4 × 4: row 0 starts at x = 1, 5; row 1 (shifted by 2) at x = 3, 7
    σ = _σ(Tiling((4, 4); stagger = (2, 0), kinds = [:a]), closed((10, 8)))
    ref = zeros(Int32, 10, 8)
    ref[1:4, 1:4] .= 1
    ref[5:8, 1:4] .= 2
    ref[3:6, 5:8] .= 3
    ref[7:10, 5:8] .= 4
    @test σ == ref
    # :clip also keeps the cut boxes: row 0 at x = 1, 5, 9 (9:10); row 1 the leading part
    # 1:2, then 3, 7
    σ = _σ(Tiling((4, 4); stagger = (2, 0), partial = :clip, kinds = [:a]), closed((10, 8)))
    ref = zeros(Int32, 10, 8)
    ref[1:4, 1:4] .= 1
    ref[5:8, 1:4] .= 2
    ref[9:10, 1:4] .= 3
    ref[1:2, 5:8] .= 4
    ref[3:6, 5:8] .= 5
    ref[7:10, 5:8] .= 6
    @test σ == ref
    # a shift inside the spacing leaves no leading part: boxes 2 apart, shift 1
    σ = _σ(
        Tiling((2, 2); spacing = (2, 0), stagger = (1, 0), partial = :clip, kinds = [:a]),
        closed((8, 4))
    )
    @test σ[:, 3] == Int32[0, 3, 3, 0, 0, 4, 4, 0]
end

@testitem "staggered Tiling: no stagger is today's Tiling" setup = [StaggerSetup] tags = [
    :potts, :layouts,
] begin
    for (lat, kw) in (
            (closed((17, 13)), (; spacing = (1, 2))),
            (closed((17, 13)), (; spacing = (1, 2), partial = :clip)),
            (xper((17, 13)), (; spacing = 1)),
            (xper((20, 12)), (; spacing = 1, region = (3:18, 2:11))),
        )
        @test _σ(Tiling((3, 2); kinds = [:a], kw...), lat) ==
            _σ(Tiling((3, 2); stagger = (0, 0), kinds = [:a], kw...), lat)
    end
    # :wrap without a stagger, on a periodic axis that the region covers: no box crosses
    # the seam, so it is today's (unwrapped) Tiling
    lat = xper((24, 12))
    @test _σ(Tiling((4, 3); spacing = (2, 0), partial = :wrap, kinds = [:a]), lat) ==
        _σ(Tiling((4, 3); spacing = (2, 0), kinds = [:a]), lat)
end

@testitem "staggered Tiling: remake and repr keep the stagger" setup = [
    StaggerSetup,
] tags = [:potts, :layouts] begin
    l = Tiling((4, 4); stagger = (2, 0), partial = :wrap, kinds = [:a, :b])
    lat = xper((16, 16))
    @test _σ(remake(l), lat) == _σ(l, lat)
    @test _σ(eval(Meta.parse(repr(l))), lat) == _σ(l, lat)
    # remake changes the stagger
    @test _σ(remake(l; stagger = (0, 0)), lat) ==
        _σ(Tiling((4, 4); partial = :wrap, kinds = [:a, :b]), lat)
end

@testitem "staggered Tiling: refused arguments name the fix" setup = [StaggerSetup] tags = [
    :potts, :layouts,
] begin
    # a bare integer: which axis?
    @test_throws "stagger = (2, 0)" Tiling((4, 4); stagger = 2, kinds = [:a])
    @test_throws ArgumentError Tiling((4, 4); stagger = 2, kinds = [:a])
    # 2D only
    @test_throws "2D lattices only" Tiling((4, 4, 4); stagger = (2, 0, 0), kinds = [:a])
    # one axis at a time
    @test_throws "one axis" Tiling((4, 4); stagger = (2, 2), kinds = [:a])
    @test_throws "non-negative" Tiling((4, 4); stagger = (-1, 0), kinds = [:a])
    # a shift of a whole box step is no stagger
    @test_throws "less than" Tiling((4, 4); spacing = 1, stagger = (5, 0), kinds = [:a])
    @test_throws "jitter" Tiling(
        (4, 4); spacing = 2, jitter = 1, seed = 1, stagger = (2, 0), kinds = [:a]
    )
    @test_throws "`partial`" Tiling((4, 4); partial = :bad, kinds = [:a])
    # :wrap needs a periodic staggered axis, covered whole, a multiple of the box step
    l = Tiling((4, 4); stagger = (2, 0), partial = :wrap, kinds = [:a])
    @test_throws "periodic" layout(l, closed((16, 16)))
    @test_throws "whole axis" layout(
        Tiling(
            (4, 4); stagger = (2, 0), partial = :wrap, region = (1:12, 1:16),
            kinds = [:a]
        ),
        xper((16, 16))
    )
    @test_throws "multiple" layout(l, xper((18, 16)))
    @test_throws ArgumentError layout(l, xper((18, 16)))
end
