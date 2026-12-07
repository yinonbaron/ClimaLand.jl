using Test
using ClimaLand.Soil.Biogeochemistry

const CLASSIC = Biogeochemistry.CLASSIC
const D1_API_MANUAL = normpath(
    joinpath(
        @__DIR__,
        "..",
        "..",
        "..",
        "..",
        "docs",
        "src",
        "APIs",
        "soil",
        "SoilBiogeochemistry.md",
    ),
)

function d1_advance_docstring(name)
    binding = Docs.Binding(CLASSIC, name)
    metadata = Docs.meta(CLASSIC)
    haskey(metadata, binding) || return nothing
    documents = metadata[binding].docs
    isempty(documents) && return nothing
    return join(String.(only(values(documents)).text))
end

@testset "CLASSIC Stage D1 public advances are documented" begin
    manual_lines = split(read(D1_API_MANUAL, String), '\n')
    prefix = "ClimaLand.Soil.Biogeochemistry.CLASSIC."
    for name in (:advance_stage_d1, :advance_stage_d1!)
        documentation = d1_advance_docstring(name)
        @test !isnothing(documentation)
        if !isnothing(documentation)
            @test occursin("# Arguments", documentation)
            @test occursin("# Returns", documentation)
            @test occursin("See also", documentation)
            @test all(length(line) <= 92 for line in split(documentation, '\n'))
        end
        @test count(==(prefix * string(name)), manual_lines) == 1
    end
end
