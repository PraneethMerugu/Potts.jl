# Acceptance test (D-172): automatic per-cell colors separate neighboring ids.
#
# Moved from `lib/MakiePotts/test/acceptance/cell_colors.jl` when the Makie extensions
# replaced MakiePotts (D-410, #344). The thresholds, the id windows, the color measure, the
# negative controls and the checks (a) to (f) are the old file's. Only the way to get the
# package's colors is new: they are read from the pixels of `pottsplot(u; color = :cell)`
# and `color = :kind`, not from the encodings of MakiePotts, which are gone.
#
# The defect. An earlier palette mapped the key `(UInt64(id) << 32) ⊻ generation` of a cell
# to the hue `frac(key · φ⁻¹)`. Since frac(2³² · φ⁻¹) ≈ 0.497, hues alternate between about
# 0.5 and about 1.0 and drift −0.005 per id: ids two apart get nearly the same color. Cells
# born together are neighbors, so without outlines a colony looks like two colors. From id
# 2²⁰ up the product exceeds Float64's integer range and hue resolution collapses; near id
# 4·10⁹ every cell gets the same color.
#
# The hash and the palette are free: the measure is perceptual (CIE Lab ΔE*76 from the sRGB
# color), so any saturation, value or palette works.
#
# (a) neighbor separation: ids at distance 1..8 are confusable (ΔE < 10) for at most 12 %
#     of pairs, at each distance, for generations 0 and 1, for ids 1..2000 and for two
#     high-id windows (a random hue gives about 5 %; the old formula gives 100 % at even
#     distances);
# (b) determinism and stability: a cell's color is a function of its identity only: the
#     same across calls, states, site layouts and which other cells are present;
# (c) generation distinguishes: the same id at another generation gets another color
#     (≤ 12 % confusable), so a reused cell number does not look like the old cell;
# (d) spread: the hues of ids 1..2000 cover every twelfth of the hue circle, and ≥ 95 % of
#     16-id windows of consecutive ids touch ≥ 6 of the 12 hue bins;
# (e) negative control: the metric run on a local copy of the old formula fails (a), (d)
#     and the high-id case, and passes on a local good reference (splitmix64, then hue);
# (f) regression guard: the kind colors of kinds 1..8 stay pairwise distinct (ΔE ≥ 15).
#
# The ids of the last window (4·10⁹) are above `typemax(Int32)`, so no `CPMState` holds
# them. That window calls the extension's color function,
# `CorePottsMakieExt._cell_color(id, generation)`, and so does the exact inequality of (c).
# A check ties the function to the pixels of the other ids.
@testitem "per-cell colors separate neighboring ids (D-172)" setup = [
    MakieSetup,
] tags = [:makie] begin
    using CairoMakie, PottsDynamics
    using CairoMakie: Makie
    using .MakieSetup: site_figure, site_colors, initial_state, CorePotts

    const CONFUSABLE_DE = 10.0     # ΔE*76 below this reads as "the same color" at cell size
    const MAX_CONFUSABLE = 0.12    # per distance; a uniform random hue gives ≈ 0.05
    const DISTANCES = 1:8

    # --- color measure (implementation-independent) --------------------------------------

    _linear(c) = c <= 0.04045 ? c / 12.92 : ((c + 0.055) / 1.055)^2.4
    _labf(t) = t > 216 / 24389 ? cbrt(t) : (24389 / 27 * t + 16) / 116

    """sRGB triple → CIE Lab (D65)."""
    function _lab(rgb::NTuple{3, Float64})
        r, g, b = map(_linear, rgb)
        x = 0.4124564r + 0.3575761g + 0.1804375b
        y = 0.2126729r + 0.7151522g + 0.072175b
        z = 0.0193339r + 0.119192g + 0.9503041b
        fx, fy, fz = _labf(x / 0.95047), _labf(y), _labf(z / 1.08883)
        return (116fy - 16, 500(fx - fy), 200(fy - fz))
    end
    _delta_e(a, b) = sqrt(sum(abs2, a .- b))

    function _hue(rgb::NTuple{3, Float64})
        r, g, b = rgb
        hi, lo = max(r, g, b), min(r, g, b)
        chroma = hi - lo
        chroma == 0 && return NaN
        h = if hi == r
            mod((g - b) / chroma, 6)
        elseif hi == g
            (b - r) / chroma + 2
        else
            (r - g) / chroma + 4
        end
        return h / 6
    end

    function _triple(colour)
        c = convert(Makie.RGBf, Makie.to_color(colour))
        return (Float64(c.r), Float64(c.g), Float64(c.b))
    end

    """Fraction of pairs (i, i + d) in a colour sequence that are confusable, for each d."""
    function confusable_fractions(colours)
        return map(DISTANCES) do d
            labs = map(_lab, colours)
            n = length(labs) - d
            count(i -> _delta_e(labs[i], labs[i + d]) < CONFUSABLE_DE, 1:n) / n
        end
    end

    hue_bins(colours) = Set(floor(Int, 12 * h) for h in map(_hue, colours) if isfinite(h))

    function window_bin_counts(colours; width = 16)
        return [
            length(hue_bins(colours[s:(s + width - 1)]))
                for s in 1:width:(length(colours) - width + 1)
        ]
    end

    # --- the package path: a state → `pottsplot` → the color of each cell's site ---------

    """
    A state whose sites are owned by the cells `ids`, one site each, in the given order.
    Cells that are not in `ids` own no site. `kinds` are the kinds of `ids`.
    """
    function identity_state(ids, generation; kinds = fill(1, length(ids)), rows = 50)
        σ = zeros(Int32, rows, cld(length(ids), rows))
        σ[eachindex(ids)] .= ids
        all_kinds = ones(Int32, maximum(ids))
        all_kinds[ids] .= kinds
        u = initial_state(σ, all_kinds)
        u.cell.generation .= generation
        return u
    end

    """The drawn colors of the cells of a state, as sRGB triples, keyed by cell number."""
    function package_colors(u; color = :cell)
        σ = CorePotts.ownership(u)
        fig, _, _ = site_figure(u; dims = size(σ), color)
        drawn = site_colors(fig, size(σ))
        return Dict(Int(σ[i]) => _triple(drawn[i]) for i in eachindex(σ) if σ[i] > 0)
    end

    """The drawn colors of ids `ids` at one generation, in id order."""
    function package_sequence(ids, generation)
        table = package_colors(identity_state(ids, generation))
        return [table[id] for id in ids]
    end

    """The colors of ids `ids` from the extension's color function."""
    function function_sequence(ids, generation)
        ext = Base.get_extension(CorePotts, :CorePottsMakieExt)
        return [_triple(ext._cell_color(id, generation)) for id in ids]
    end

    # --- local references: the old formula (negative control) and a good hash -------------

    function _ref_hsv(h, s = 0.62, v = 0.88)
        sector = 6h
        i = floor(Int, sector)
        f = sector - i
        p, q, t = v * (1 - s), v * (1 - s * f), v * (1 - s * (1 - f))
        m = mod(i, 6)
        if m == 0
            return (v, t, p)
        elseif m == 1
            return (q, v, p)
        elseif m == 2
            return (p, v, t)
        elseif m == 3
            return (p, q, v)
        elseif m == 4
            return (t, p, v)
        else
            return (v, p, q)
        end
    end
    _ref_key(id, generation) = (UInt64(id) << 32) ⊻ UInt64(generation)
    """The formula on the base (bba4d963): golden-ratio hue of the raw key."""
    function old_colour(id, generation)
        return _ref_hsv(mod(Float64(_ref_key(id, generation)) * 0.6180339887498949, 1.0))
    end

    function _splitmix64(x::UInt64)
        x += 0x9e3779b97f4a7c15
        x = (x ⊻ (x >> 30)) * 0xbf58476d1ce4e5b9
        x = (x ⊻ (x >> 27)) * 0x94d049bb133111eb
        return x ⊻ (x >> 31)
    end
    """A good reference: splitmix64 of the key, its top 53 bits as the hue."""
    function good_colour(id, generation)
        return _ref_hsv(Float64(_splitmix64(_ref_key(id, generation)) >> 11) * 2.0^-53)
    end

    passes_separation(colours) = all(<=(MAX_CONFUSABLE), confusable_fractions(colours))

    const LOW_IDS = 1:2000
    const HIGH_WINDOWS = ((2^20):(2^20 + 2000), 4_000_000_000:4_000_002_000)

    @testset "per-cell colors separate neighboring ids" begin
        @testset "(e) negative control: the metric catches the old formula" begin
            for generation in (0, 1)
                old = [old_colour(id, generation) for id in LOW_IDS]
                fractions = confusable_fractions(old)
                @test fractions[2] > 0.9 && fractions[4] > 0.9     # ids two and four apart
                @test !passes_separation(old)
                @test count(<(6), window_bin_counts(old)) >
                    0.9 * length(window_bin_counts(old))
                good = [good_colour(id, generation) for id in LOW_IDS]
                @test passes_separation(good)
                @test length(hue_bins(good)) == 12
                @test count(>=(6), window_bin_counts(good)) >=
                    0.95 * length(window_bin_counts(good))
            end
            far = [old_colour(id, 1) for id in last(HIGH_WINDOWS)]
            @test all(==(1.0), confusable_fractions(far))    # one color for every cell
            @test passes_separation([good_colour(id, 1) for id in last(HIGH_WINDOWS)])
            # Old type colours pass the guard (f), so (f) only forbids regressions.
            old_types = [_lab(_ref_hsv(mod(t * 0.6180339887498949, 1.0))) for t in 1:8]
            @test minimum(
                _delta_e(old_types[i], old_types[j]) for i in 1:8
                    for j in (i + 1):8
            ) >=
                15
        end

        @testset "(a) neighboring ids get clearly different colors" begin
            for generation in (0, 1)
                fractions = confusable_fractions(package_sequence(LOW_IDS, generation))
                for (d, fraction) in zip(DISTANCES, fractions)
                    @test fraction <= MAX_CONFUSABLE
                end
            end
            drawable = filter(w -> last(w) <= typemax(Int32), collect(HIGH_WINDOWS))
            @test length(drawable) == 1
            for window in drawable
                fractions = confusable_fractions(package_sequence(window, 1))
                @test all(<=(MAX_CONFUSABLE), fractions)
            end
            for window in HIGH_WINDOWS
                fractions = confusable_fractions(function_sequence(window, 1))
                @test all(<=(MAX_CONFUSABLE), fractions)
            end
            # the color function is the one that `pottsplot` draws with
            for (ids, generation) in ((LOW_IDS, 0), (LOW_IDS, 1), (first(HIGH_WINDOWS), 1))
                drawn = package_sequence(ids, generation)
                computed = function_sequence(ids, generation)
                gap(a, b) = maximum(abs.(a .- b))
                @test all(gap.(drawn, computed) .<= 1 / 255)
            end
        end

        @testset "(b) a cell's color depends only on its identity" begin
            ids = 1:80
            whole = package_colors(identity_state(ids, 1))
            again = package_colors(identity_state(ids, 1))
            @test whole == again
            # Another state: another subset, reversed and shuffled site order, another
            # layout. Every shared cell keeps its color.
            subset = collect(reverse(25:80))
            shuffled = subset[[mod1(5k, length(subset)) for k in eachindex(subset)]]
            @test allunique(shuffled)
            later = package_colors(identity_state(shuffled, 1; rows = 7))
            @test all(later[x] == whole[x] for x in subset)
            σ = zeros(Int32, 6, 4)
            σ[2, 2] = 30
            σ[5, 3] = 31
            kinds = ones(Int32, 31)
            kinds[30:31] .= (2, 3)
            sparse_colors = package_colors(initial_state(σ, kinds))
            @test sparse_colors[30] == whole[30]
            @test sparse_colors[31] == whole[31]
        end

        @testset "(c) another generation of the same id gets another color" begin
            ids = 1:500
            # (the exact check reads the color function: a pixel has 8 bits per channel, so
            # two different colors can round to the same pixel)
            @test all(function_sequence(ids, 1) .!= function_sequence(ids, 2))
            first_generation = package_sequence(ids, 1)
            second_generation = package_sequence(ids, 2)
            confusable = count(
                i -> _delta_e(_lab(first_generation[i]), _lab(second_generation[i])) <
                    CONFUSABLE_DE, eachindex(ids)
            )
            @test confusable <= MAX_CONFUSABLE * length(ids)
        end

        @testset "(d) colors spread over the hue circle" begin
            for generation in (0, 1)
                colors = package_sequence(LOW_IDS, generation)
                @test length(hue_bins(colors)) == 12
                windows = window_bin_counts(colors)
                @test count(>=(6), windows) >= 0.95 * length(windows)
            end
        end

        @testset "(f) kind colors stay distinct" begin
            u = identity_state(1:8, 1; kinds = 1:8, rows = 4)
            kinds = package_colors(u; color = :kind)
            labs = [_lab(kinds[k]) for k in 1:8]
            @test minimum(_delta_e(labs[i], labs[j]) for i in 1:8 for j in (i + 1):8) >= 15
        end
    end
end
