using Test

import NCDatasets
import TOML
import ClimaComms
import ClimaLand
ClimaComms.@import_required_backends

include(joinpath(@__DIR__, "casa_litter_tape.jl"))

using .CASALitterTape

const TEST_SITES = (
    "temperate_freezethaw",
    "semiarid_drydown",
    "wet_tropical",
    "boreal_permafrost",
)

function synthetic_tape_data()
    layer_thickness = [0.2, 0.3, 0.5]
    active_layer = Bool[true, true, false]
    surface_litter_flux = [
        3e-6 6e-6
        2e-6 4e-6
        1e-6 2e-6
    ]
    mapped = zeros(3, 7, 3, 2)
    receiver_pool = (1, 4, 2)
    active_depth = sum(layer_thickness[active_layer])
    for record in axes(mapped, 4), source in axes(mapped, 3)
        mapped[active_layer, receiver_pool[source], source, record] .=
            surface_litter_flux[source, record] / active_depth
    end
    transported = dropdims(sum(mapped; dims = 3); dims = 3)
    return LitterTapeData(
        [1800.0, 3600.0],
        layer_thickness,
        active_layer,
        surface_litter_flux,
        mapped,
        transported,
        zeros(size(transported)),
        zeros(2),
    )
end

function synthetic_metadata(site_id)
    return LitterTapeMetadata(;
        site_id,
        calendar = "365_day",
        interval_seconds = 1800.0,
        layer_geometry = "synthetic-three-layer-column",
        bedrock_layer = 2,
        temporal_semantics = "start-state CASA turnover; end-of-interval record",
        receiver_policy = "CASA turnover enters CLM transported carbon input only",
    )
end

function synthetic_provenance()
    return LitterTapeProvenance(
        ProvenanceFile(
            "validated-pre-historical-checkpoint.hdf5",
            repeat("a", 64),
        ),
        [
            ProvenanceFile("met_1901.nc", repeat("b", 64)),
            ProvenanceFile("phenology.txt", repeat("c", 64)),
        ],
        "CASA day-of-year and 1800-second timestep aligned to CLM",
    )
end

function fixed_interval_casa_model()
    FT = Float64
    day = FT(86400)
    parameters = ClimaLand.Vegetation.CASA.CASAPlantModelParameters{FT}(;
        allocation = (FT(0.4), FT(0.2), FT(0.4)),
        turnover_rates = ntuple(_ -> FT(2) / day, 3),
        maintenance_rates = ntuple(_ -> zero(FT), 3),
        plant_nitrogen = ntuple(_ -> zero(FT), 3),
        leaf_phosphorus_to_nitrogen = inv(FT(15)),
        labile_loss_rate = zero(FT),
        specific_leaf_area = one(FT),
        minimum_leaf_area_index = zero(FT),
        maximum_leaf_area_index = FT(100),
        shedding_temperature = FT(277.15),
        cold_turnover_maximum = zero(FT),
        cold_turnover_exponent = FT(3),
        drought_turnover_maximum = zero(FT),
        drought_turnover_exponent = FT(3),
        freezing_temperature = FT(273.15),
    )
    drivers = ClimaLand.Vegetation.CASA.PrescribedDrivers(
        _ -> zero(FT),
        _ -> FT(290),
        _ -> FT(290),
        _ -> one(FT),
        _ -> FT(2),
        _ -> one(FT),
        _ -> zero(FT),
    )
    domain = ClimaLand.Domains.Point(;
        z_sfc = zero(FT),
        context = ClimaComms.context(),
    )
    return ClimaLand.Vegetation.CASA.CASAPlantModel{FT}(;
        parameters,
        drivers,
        domain,
        temporal_mode = ClimaLand.Vegetation.CASA.FixedInterval(FT(1800)),
    )
end

function synthetic_litter_adapter()
    FT = Float64
    thicknesses = FT[0.2, 0.3, 0.5]
    geometry = ClimaLand.Soil.Biogeochemistry.CLM5BGC.layer_geometry(
        thicknesses;
        bedrock_layer = 2,
    )
    parameters = ClimaLand.CLM5BGCLitterCouplingParameters{FT}(;
        leaf_metabolic_fraction = FT(0.5),
        root_metabolic_fraction = FT(0.25),
        leaf_lignin_fraction = FT(0.2),
        root_lignin_fraction = FT(0.3),
        leaf_efolding_depth = FT(0.1),
        rooting_depth = FT(0.5),
    )
    return ClimaLand.CASACLM5BGCLitterAdapter(parameters, geometry)
end

@testset "CASA lifecycle generates start-state litter tape" begin
    model = fixed_interval_casa_model()
    adapter = synthetic_litter_adapter()
    metadata = synthetic_metadata(first(TEST_SITES))
    forcing_updates = Float64[]
    initial_carbon = (0.09, 0.37, 0.14, 0.0)
    initialize_state!(Y) = begin
        for (name, value) in zip(ClimaLand.prognostic_vars(model), initial_carbon)
            getproperty(Y.casa_plant, name) .= value
        end
    end

    mktempdir() do directory
        path = joinpath(directory, "generated.nc")
        generate_litter_tape(
            path,
            model,
            adapter;
            metadata,
            provenance = synthetic_provenance(),
            nsteps = 2,
            initialize_state!,
            update_forcing! = time -> push!(forcing_updates, time),
        )
        @test validate_litter_tape(path).valid
        @test forcing_updates == [0.0, 1800.0]
        NCDatasets.NCDataset(path) do tape
            expected_first = collect(initial_carbon[1:3]) .* (2 / 86400)
            @test tape["surface_litter_flux"][:, 1] ≈ expected_first rtol =
                16eps(Float64)
            @test tape["surface_litter_flux"][:, 2] ≈
                  expected_first .* (23 / 24) rtol = 32eps(Float64)
            @test tape["time"].var[:] == [1800.0, 3600.0]
        end
    end
end

@testset "CASA litter tape schema and manifest" begin
    data = synthetic_tape_data()
    provenance = synthetic_provenance()

    mktempdir() do directory
        entries = BundleEntry[]
        for site in TEST_SITES
            path = joinpath(directory, "$site.nc")
            metadata = synthetic_metadata(site)
            write_litter_tape(path, data, metadata, provenance)
            report = validate_litter_tape(path)
            @test report.valid
            @test isempty(report.errors)
            push!(entries, BundleEntry(site, basename(path), sha256sum(path)))

            NCDatasets.NCDataset(path) do tape
                @test tape.attrib["schema"] ==
                      "climaland-casa-clm5bgc-litter-tape"
                @test tape.attrib["site_id"] == site
                @test tape.attrib["receiver_policy"] == metadata.receiver_policy
                @test tape["surface_litter_flux"].attrib["units"] ==
                      "kg C m-2 s-1"
                @test tape["transported_carbon_input"].attrib["units"] ==
                      "kg C m-3 s-1"
                @test tape["direct_carbon_input"][:, :, :] == zeros(3, 7, 2)
                @test tape["root_exudation"][:] == zeros(2)
            end
        end

        manifest_path = write_bundle_manifest(
            directory,
            entries,
            synthetic_metadata(first(TEST_SITES)),
            provenance,
        )
        manifest = TOML.parsefile(manifest_path)
        @test manifest["schema_version"] == 1
        @test manifest["interval_seconds"] == 1800.0
        @test manifest["calendar"] == "365_day"
        @test getindex.(manifest["site"], "id") == collect(TEST_SITES)
        @test all(getindex.(manifest["site"], "record_count") .== 2)
        @test all(getindex.(manifest["site"], "layer_count") .== 3)
        @test all(getindex.(manifest["site"], "bedrock_layer") .== 2)
        @test manifest["provenance"]["initial_checkpoint"]["sha256"] ==
              repeat("a", 64)
        @test length(manifest["provenance"]["forcing"]) == 2
        @test validate_litter_tape_bundle(manifest_path).valid
    end
end

@testset "CASA litter tape is deterministic" begin
    data = synthetic_tape_data()
    metadata = synthetic_metadata(first(TEST_SITES))
    provenance = synthetic_provenance()
    mktempdir() do directory
        first_path = joinpath(directory, "first.nc")
        second_path = joinpath(directory, "second.nc")
        write_litter_tape(first_path, data, metadata, provenance)
        write_litter_tape(second_path, data, metadata, provenance)
        @test sha256sum(first_path) == sha256sum(second_path)
    end
end

@testset "CASA litter tape rejects boundary violations" begin
    valid = synthetic_tape_data()
    nonzero_direct = LitterTapeData(
        valid.timestep_end,
        valid.layer_thickness,
        valid.active_layer,
        valid.surface_litter_flux,
        valid.mapped_transported_carbon_input,
        valid.transported_carbon_input,
        fill(1e-12, size(valid.direct_carbon_input)),
        valid.root_exudation,
    )
    @test_throws ArgumentError validate_litter_tape_data(nonzero_direct)

    nonzero_exudation = LitterTapeData(
        valid.timestep_end,
        valid.layer_thickness,
        valid.active_layer,
        valid.surface_litter_flux,
        valid.mapped_transported_carbon_input,
        valid.transported_carbon_input,
        valid.direct_carbon_input,
        [0.0, 1e-12],
    )
    @test_throws ArgumentError validate_litter_tape_data(nonzero_exudation)

    leaking = copy(valid.mapped_transported_carbon_input)
    leaking[3, 1, 1, 1] = 1e-6
    below_bedrock = LitterTapeData(
        valid.timestep_end,
        valid.layer_thickness,
        valid.active_layer,
        valid.surface_litter_flux,
        leaking,
        dropdims(sum(leaking; dims = 3); dims = 3),
        valid.direct_carbon_input,
        valid.root_exudation,
    )
    @test_throws ArgumentError validate_litter_tape_data(below_bedrock)
end
