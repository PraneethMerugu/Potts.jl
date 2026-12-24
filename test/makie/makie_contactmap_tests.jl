# `contactmap` (D-410): the boundary length between every two kinds as a symmetric heatmap,
# against a count of the pairs of neighboring sites, with the kind names on the axes.

@testitem "contactmap: the boundary lengths by kind" setup = [MakieSetup] tags = [
    :makie,
] begin
    using .MakieSetup
    sol = sheet()
    prob = sol.prob
    n = length(sol.t)
    kinds = [:medium, :dark, :light]
    # Moore(1) on a closed lattice, each pair of sites once, by the kinds of the owners
    function lengths(u)
        σ, k = ownership(u), cell_kinds(u)
        slot(s) = s == 0 ? 1 : k[s] + 1
        L = zeros(3, 3)
        for I in CartesianIndices(σ), d in ((1, 0), (0, 1), (1, 1), (1, -1))
            J = I + CartesianIndex(d)
            (checkbounds(Bool, σ, J) && σ[I] != σ[J]) || continue
            a, b = slot(σ[I]), slot(σ[J])
            L[a, b] += 1
            a == b || (L[b, a] += 1)
        end
        return L
    end
    total(L) = sum(L[a, b] for a in 1:3 for b in a:3)
    oracle = lengths.(sol.u)
    @test allunique(oracle) && oracle[1][2, 3] > 0
    # the oracle agrees with the library's own count
    library = PottsDynamics.boundary_lengths(prob, sol.u[1])
    @test all(library[(kinds[a], kinds[b])] == oracle[1][a, b] for a in 1:3 for b in a:3)
    drawn(plt) = only(plots_of(Heatmap, plt))[3][]        # Makie stores Float32
    fig, ax, plt = contactmap(sol)
    @test ax isa Axis && plt isa Makie.Plot{contactmap}
    @test drawn(plt) ≈ oracle[n]
    for i in 1:n
        plt.index = i
        @test drawn(plt) ≈ oracle[i]
        @test !(drawn(plt) ≈ oracle[mod1(i + 1, n)])        # control: another save
        @test drawn(contactmap(sol; index = i).plot) ≈ oracle[i]
    end
    # fractions of the total: each pair of kinds counts once
    for i in (1, n)
        shares = drawn(contactmap(prob, sol.u[i]; normalize = true).plot)
        @test shares ≈ oracle[i] ./ total(oracle[i])
        @test total(shares) ≈ 1.0f0
    end
    plt.normalize = true
    @test drawn(plt) ≈ oracle[n] ./ total(oracle[n])
    # the other sources
    frames = PottsFrames(KeptFrames(sol); prob)
    integ = init(prob, SequentialCPM())
    step!(integ, 2, true)
    @test drawn(contactmap(frames; index = 2).plot) ≈ oracle[2]
    @test drawn(contactmap(integ).plot) ≈ lengths(current_state(integ))
    @test drawn(contactmap(prob).plot) ≈ lengths(prob.u0)
    o = Observable{Any}(prob)
    plt = contactmap(o).plot
    o[] = remake(prob; u0 = sol.u[3])
    @test drawn(plt) ≈ oracle[3]
    @test drawn(contactmap!(Axis(fig[1, 3]), sol; index = 1)) ≈ oracle[1]
end

@testitem "contactmap: the axes have the kind names" setup = [MakieSetup] tags = [
    :makie,
] begin
    using .MakieSetup
    sol = sheet()
    fig, ax, plt = contactmap(sol; index = 1)
    image(fig)
    for (axis, ticks) in ((ax.xaxis, ax.xticks[]), (ax.yaxis, ax.yticks[]))
        # the labels, at the middle of the rows of the heatmap
        @test string.(ticks[2]) == ["medium", "dark", "light"]
        shown = [string(l) for l in axis.ticklabels[]]
        @test shown == ["medium", "dark", "light"]
    end
    # each label is on the row of its kind
    h = only(plots_of(Heatmap, plt))
    centers(d) = (v = collect(h[d][]); length(v) == 4 ? (v[1:3] .+ v[2:4]) ./ 2 : v)
    @test collect(ax.xticks[][1]) ≈ centers(1) && collect(ax.yticks[][1]) ≈ centers(2)
    # the color bar covers the values
    lo, hi = Colorbar(fig[1, 2], plt).limits[]
    @test lo <= 0 && hi >= maximum(h[3][])
end

@testitem "contactmap refuses a state without a lattice" setup = [MakieSetup] tags = [
    :makie,
] begin
    using .MakieSetup
    sol = sheet()
    @test_throws ArgumentError contactmap(sol.u[1])
    @test_throws ArgumentError contactmap(PottsFrames(KeptFrames(sol)))
    for i in (0, length(sol.t) + 1)
        @test_throws ArgumentError contactmap(sol; index = i)
    end
    @test_throws ArgumentError contactmap(sol.prob; index = 1)
    @test_throws Makie.InvalidAttributeError contactmap(sol; normalise = true)
    # control
    @test contactmap(sol.prob, sol.u[1]) isa Makie.FigureAxisPlot
end
