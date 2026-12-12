# The model built in docs/models/graner_glazier.jl. The page shows its fragments (the lines
# after each `#> name` marker, up to the next marker or `#<`) and then runs the whole file;
# lib/PottsModels/test/tutorial_models_tests.jl checks that it compiles to the same problem
# as `PottsModels.GranerGlazier`.
@potts_model CellSorting begin
    #> lattice
    @structural_parameters begin
        lattice = (72, 72)
    end
    @lattice Lattice(lattice; boundary = Periodic(), neighborhood = Moore(1))
    @neighborhoods proposal = Moore(1)
    #> kinds
    @kinds medium dark light
    #> parameters
    @parameters begin
        λ = 1.0
        V₀ = 40.0
        T = 10.0
        J[medium, medium] = 0
        J[medium, dark] = 16
        J[medium, light] = 16
        J[dark, dark] = 2
        J[dark, light] = 11
        J[light, light] = 14
    end
    #<
    @energy begin
        #> area
        cells(dark, light) => λ * (volume - V₀)^2
        #> contacts
        contacts => J[kind, neighbor_kind]
        #<
    end
    #> sweep
    @sweep Metropolis(; temperature = T)
end
