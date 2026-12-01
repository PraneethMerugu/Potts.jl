# Process-wide statistical acceptance and convergence-order helpers (`Main.PottsStats`).
# Defined once in `Main` (following `devices.jl`) so multiple ReTestItems `@testsetup`
# modules import the exact same bindings without export collisions on a `@testitem`.
if !isdefined(Main, :PottsStats)
    Core.eval(Main, :(module PottsStats end))
    # the binding is newer than this block's world: read it in the latest world
    Base.include(
        Base.invokelatest(getglobal, Main, :PottsStats),
        joinpath(@__DIR__, "stats_body.jl")
    )
end
using Main.PottsStats: required_n, stat_accept, observed_orders, observed_order
