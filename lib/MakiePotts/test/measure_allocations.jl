using MakiePotts
using MakiePotts: encode_frame, render_frame_conformance

include("allocation_fixture.jl")

measurements = allocation_measurements()
for name in propertynames(measurements)
    println(name, " = ", getproperty(measurements, name), " bytes")
end
