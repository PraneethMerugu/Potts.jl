# Link, angle, contact and site terms read only what a copy does not change, or what ΔH
# applies (#232, D-397). ΔH evaluates a `links(…)` or `angles(…)` term on the copy's two
# cells with their stored values, and a `contacts` or `sites` term on the pairs or the
# site at the target, so a shape descriptor (`eccentricity`, `orientation`, …, D-381),
# which every copy of its cell changes, is refused there, as an `@on_copy`-written cell
# variable is. Each refusal has a valid control: a static cell variable, a descriptor kept
# in a cell variable between sweeps, the descriptor in a cell term, and a population fold
# over the descriptor (exact, D-041). A descriptor beside a fold is still refused.

@testitem "link, angle, contact, site terms: copy-varying reads refused (#232)" tags = [
    :potts, :symbolic,
] begin
    using Potts
    using Potts: PottsCompileError
    nmodel = Ref(0)
    function build(body)
        m = Module()
        Core.eval(m, :(using Potts))
        name = Symbol(:CopyVaryingReads, nmodel[] += 1)
        return mtkcompile(
            Core.eval(
                m, quote
                    @potts_model $name begin
                        @kinds medium seg
                        @relationship chain(cell, cell) ordered = true
                        @variables begin
                            y(cell) = 0.0
                            s(cell) = 1.0
                            e(cell) = 0.0
                        end
                        @lattice Lattice((40, 24); neighborhood = Moore(1))
                        @energy cells => (volume - 9)^2
                        $(body.args...)
                        @sweep Metropolis(; temperature = 2.0)
                    end
                    $name(; name = :p)
                end
            )
        )
    end
    function refusal(body)
        try
            build(body)
        catch e
            while e isa LoadError
                e = e.error
            end
            return e
        end
        return nothing
    end
    says(e, words...) = e isa PottsCompileError &&
        all(w -> occursin(w, sprint(showerror, e)), words)

    names = (:eccentricity, :orientation, :major_length, :minor_length, :polar_moment)
    @test Set(Potts._SHAPE_NAMES) == Set(names)
    @testset "a shape descriptor in a link term" begin
        for n in names
            e = refusal(
                quote
                    @energy links(chain) => $n[a] * (distance - 5)^2
                end
            )
            @test says(e, "`$n` changes with every copy", "a link term", "@after_mcs")
        end
    end
    # read bare, a descriptor gets the same message, with the `@after_mcs` hint
    @testset "a bare shape descriptor" begin
        cases = (
            "a link term" => quote
                @energy links(chain) => eccentricity * (distance - 5)^2
            end,
            "an angle term" => quote
                @energy angles(chain) => eccentricity * curvature
            end,
            "a contact term" => quote
                @energy contacts => eccentricity * (owner != neighbor_owner)
            end,
            "a site term" => quote
                @energy sites => 0.5 * eccentricity
            end,
        )
        for (what, body) in cases
            e = refusal(body)
            @test says(e, "`eccentricity` changes with every copy", what, "@after_mcs")
        end
    end
    @testset "a shape descriptor in an angle term" begin
        e = refusal(
            quote
                @energy angles(chain) => eccentricity[pivot] * curvature
            end
        )
        @test says(e, "`eccentricity` changes with every copy", "an angle term")
        e = refusal(
            quote
                @energy angles(chain) => (1.0 + major_length[a]) * (π - angle)
            end
        )
        @test says(e, "`major_length` changes with every copy", "an angle term")
    end
    # the same in a contact term: a copy changes the cell's shape and the cost of all its
    # contacts, but ΔH sees only the pairs at the target
    @testset "a shape descriptor in a contact term" begin
        for n in names
            e = refusal(
                quote
                    @energy contacts => 2.0 * $n[owner] * (owner != neighbor_owner)
                end
            )
            @test says(e, "`$n` changes with every copy", "a contact term")
        end
    end
    # and in a site term: ΔH evaluates it at the target only
    @testset "a shape descriptor in a site term" begin
        e = refusal(
            quote
                @energy sites => 0.5 * eccentricity[owner]
            end
        )
        @test says(e, "`eccentricity` changes with every copy", "a site term")
    end
    # a descriptor beside a population fold, in a product: the fold does not hide it
    @testset "a shape descriptor times a population fold" begin
        fold = :(mean(volume for c in cells))
        cases = (
            "a link term" => quote
                @energy links(chain) => 2.0 * eccentricity[a] * $fold
            end,
            "an angle term" => quote
                @energy angles(chain) => eccentricity[pivot] * $fold * curvature
            end,
            "a contact term" => quote
                @energy contacts => eccentricity[owner] * $fold * (owner != neighbor_owner)
            end,
            "a site term" => quote
                @energy sites => eccentricity[owner] * $fold
            end,
        )
        for (what, body) in cases
            e = refusal(body)
            @test says(e, "`eccentricity` changes with every copy", what)
        end
    end
    # link and angle terms keep their population folds live, not snapshotted (D-041), so a
    # descriptor inside a fold there is refused too
    @testset "a shape descriptor in a fold in a link or angle term" begin
        cases = (
            "a link term" => quote
                @energy links(chain) => mean(eccentricity for c in cells) * distance
            end,
            "an angle term" => quote
                @energy angles(chain) => mean(major_length for c in cells) * curvature
            end,
        )
        for (what, body) in cases
            e = refusal(body)
            @test says(e, "changes with every copy", what)
        end
    end
    # the fold exemption of contact and site terms is safe: a fold whose body reads the
    # current cell is not a snapshot, and the strict hoist (`_hoist_populations`) refuses it
    @testset "a population fold that reads the current cell" begin
        e = refusal(
            quote
                @energy contacts => sum(eccentricity[c] * (c == owner) for c in cells)
            end
        )
        @test says(e, "computed once per MCS", "must not read the current cell")
        # the same in a link term is not refused yet: link and angle terms are not
        # snapshotted (the snap bug, compile.jl `snap` on the `(relationship, expr)` tuples,
        # issue to follow). This flips when they are.
        e = refusal(
            quote
                @energy links(chain) => sum(volume[c] * (c == a) for c in cells)
            end
        )
        @test_broken says(e, "computed once per MCS", "must not read the current cell")
    end
    @testset "an @on_copy-written cell variable in a link or angle term" begin
        oncopy = :(@on_copy y[new] ~ y[old] + 1.0)
        e = refusal(
            quote
                $oncopy
                @energy links(chain) => y[a] * (distance - 5)^2
            end
        )
        @test says(e, "an energy reads `y`, which this on-copy update writes")
        e = refusal(
            quote
                $oncopy
                @energy angles(chain) => y[pivot] * curvature
            end
        )
        @test e isa PottsCompileError && occursin("y[pivot]", sprint(showerror, e))
    end
    @testset "controls" begin
        # a static cell variable in link and angle terms
        @test build(
            quote
                @energy links(chain) => s[a] * (distance - 5)^2
                @energy angles(chain) => s[pivot] * curvature
            end
        ) isa Potts.CompiledPottsSystem
        # the descriptor kept in a cell variable between sweeps, read in both terms
        @test build(
            quote
                @after_mcs e ~ eccentricity
                @energy links(chain) => e[a] * (distance - 5)^2
                @energy angles(chain) => e[pivot] * curvature
            end
        ) isa Potts.CompiledPottsSystem
        # the descriptor kept in a cell variable, read in a contact term
        @test build(
            quote
                @after_mcs e ~ eccentricity
                @energy contacts => 2.0 * e[owner] * (owner != neighbor_owner)
            end
        ) isa Potts.CompiledPottsSystem
        # the descriptor kept in a cell variable, read in a site term
        @test build(
            quote
                @after_mcs e ~ eccentricity
                @energy sites => 0.5 * e[owner]
            end
        ) isa Potts.CompiledPottsSystem
        # a population fold over the descriptor (a snapshot per MCS, exact, D-041) in
        # contact and site terms
        @test build(
            quote
                @energy contacts => mean(eccentricity for c in cells) *
                    (owner != neighbor_owner)
            end
        ) isa Potts.CompiledPottsSystem
        @test build(
            quote
                @energy sites => 0.5 * mean(eccentricity for c in cells)
            end
        ) isa Potts.CompiledPottsSystem
        # the descriptor in a cell term (ΔH uses its value after the copy)
        @test build(
            quote
                @energy cells(seg) => eccentricity
            end
        ) isa Potts.CompiledPottsSystem
        # the on-copy variable read bare in a cell term
        @test build(
            quote
                @on_copy y[new] ~ y[old] + 1.0
                @energy cells(seg) => 0.1 * y
            end
        ) isa Potts.CompiledPottsSystem
    end
end
