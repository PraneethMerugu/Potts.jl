# Contact and site terms refuse shape-descriptor reads (D-400). A copy changes the shape
# of the whole cell, so a contact or site term that reads `eccentricity`, `orientation`, …
# (D-381) changes at every contact or site of that cell, while ΔH evaluates the term only
# at the copy's target. Allowed: a population fold over a descriptor (a snapshot per MCS,
# D-041) and a lag of it (a ring, constant in an MCS, D-399), exact under the ΔH oracle.
# `window_mean` includes the current value and is refused. The models are D-399's
# (`LagEnergySetup`).

@testitem "contact and site terms: shape-descriptor reads refused (D-400)" setup = [
    LagEnergySetup,
] tags = [:potts, :symbolic] begin
    using PottsDynamics
    names = (:eccentricity, :orientation, :major_length, :minor_length, :polar_moment)
    @test Set(PottsDynamics._SHAPE_NAMES) == Set(names)
    # the message names the descriptor and the term, gives the alternatives, and does not
    # send the reader to a cell variable updated between sweeps
    function refused(body, n, what; kw...)
        e = lag_refusal(body; kw...)
        msg = e === nothing ? "" : sprint(showerror, e)
        return says(
            e, "`$n` changes with every copy of the cell", what, "`lag($n[owner], 1)`",
            "a cell or `interfaces` term", "a link or angle term",
            "`window_mean($n[owner], k)`"
        ) && !occursin("@after_mcs", msg)
    end
    @testset "each descriptor in a contact term" begin
        for n in names
            @test refused(
                quote
                    contacts => 2.0 * $n[owner] * (kind != neighbor_kind)
                end, n, "a contact term"
            )
            @test refused(
                quote
                    contacts => 0.5 * ($n[owner] + $n[neighbor_owner])
                end, n, "a contact term"
            )
        end
    end
    @testset "each descriptor in a site term" begin
        for n in names
            @test refused(
                quote
                    sites => 0.5 * $n[owner] * (owner > 0)
                end, n, "a site term"
            )
        end
    end
    # read bare: the same message (the check runs before the name check)
    @testset "a bare descriptor" begin
        @test refused(
            quote
                contacts => eccentricity * (kind != neighbor_kind)
            end, :eccentricity, "a contact term"
        )
        @test refused(
            quote
                sites => 0.5 * eccentricity
            end, :eccentricity, "a site term"
        )
    end
    # a descriptor beside a population fold in a product: the fold does not hide it
    @testset "a descriptor beside a population fold" begin
        fold = :(mean(volume for c in cells))
        @test refused(
            quote
                contacts => eccentricity[owner] * $fold * (kind != neighbor_kind)
            end, :eccentricity, "a contact term"
        )
        @test refused(
            quote
                sites => major_length[owner] * $fold
            end, :major_length, "a site term"
        )
    end
    # `window_mean(x, n)` is the current `x` plus its lags: the current read is refused
    @testset "window_mean of a descriptor" begin
        @test refused(
            quote
                contacts => 0.1 * window_mean(eccentricity[owner], 2)
            end, :eccentricity, "a contact term"
        )
        @test refused(
            quote
                sites => 0.1 * window_mean(orientation[owner], 3) * (owner > 0)
            end, :orientation, "a site term"
        )
    end
    # an algebraic variable that reads a descriptor stands for its definition: refused, and
    # the message names the variable. An algebraic variable is read bare (`y[owner]` is
    # refused earlier, as an indexed read of an algebraic variable).
    @testset "a descriptor read through an algebraic variable" begin
        extra = (:(@variables y(cell) = 0.0), :(@equations y ~ eccentricity))
        contact = quote
            contacts => 0.5 * y * (kind != neighbor_kind)
        end
        site = quote
            sites => 0.5 * y * (owner > 0)
        end
        for (body, what) in ((contact, "a contact term"), (site, "a site term"))
            @test refused(body, :eccentricity, what; extra)
            @test says(lag_refusal(body; extra), "algebraic variable `y ~")
        end
    end
    # on a 3D lattice the lag and cell-term alternatives refuse `orientation` too: the
    # dimension error comes first
    @testset "orientation on a 3D lattice" begin
        cube = :(Lattice((16, 16, 16); boundary = Closed(), neighborhood = Moore(1)))
        e = lag_refusal(
            quote
                contacts => 0.5 * orientation[owner] * (kind != neighbor_kind)
            end; lattice = cube, target = 64
        )
        @test says(e, "2D lattices only", "3D lattice") &&
            !occursin("lag(orientation", sprint(showerror, e))
    end
    @testset "controls" begin
        # a lag of a descriptor (D-399), at k = 1 as the message suggests
        @test lag_refusal(
            quote
                contacts => 0.05 * lag(eccentricity[owner], 1) +
                    0.05 * lag(eccentricity[neighbor_owner], 1)
                sites => 0.3 * lag(eccentricity[owner], 1) * (owner > 0)
            end
        ) === nothing
        # a population fold over a descriptor (a snapshot per MCS, D-041)
        @test lag_refusal(
            quote
                contacts => mean(eccentricity for c in cells) * (kind != neighbor_kind)
                sites => 0.5 * mean(polar_moment for c in cells) * (owner > 0)
            end
        ) === nothing
        # the descriptor in a cell term (ΔH uses its value after the copy)
        @test lag_refusal(
            quote
                cells(A) => 2.0 * eccentricity + 0.1 * orientation^2
            end
        ) === nothing
        # a static cell variable in a contact term
        @test lag_refusal(
            quote
                contacts => 0.5 * (u[owner] + u[neighbor_owner])
            end
        ) === nothing
    end
    # the lag form is exact: lags of 2 (at a saved boundary a lag of 1 equals the current
    # value), on states after several pushes and divisions, against the total energy
    @testset "a lagged descriptor in contact and site terms is exact" begin
        for body in (
                quote
                    contacts => 0.5 * lag(eccentricity[owner], 2) +
                        0.5 * lag(eccentricity[neighbor_owner], 2)
                end,
                quote
                    sites => 0.3 * lag(major_length[owner], 2) * (owner > 0)
                end,
            )
            prob = lag_problem(lag_model(body))
            sol, us = late_states(prob)
            @test any(u -> total_energy(prob, u) != total_energy(prob, flat(u)), us)
            r = selfcheck(prob, copies(prob, us))
            @test r.finite && r.worst < 1.0e-8
        end
    end
end
