using Test

import NCDatasets
import TOML
import ClimaComms
import ClimaLand
ClimaComms.@import_required_backends

include(joinpath(@__DIR__, "casa_litter_tape_production.jl"))

using .CASALitterTapeProduction

const SITE_IDENTITIES = (
    ("temperate_freezethaw", 10630, 12, 111, 70),
    ("semiarid_drydown", 152, 10, 2, 56),
    ("wet_tropical", 11568, 2, 121, 48),
    ("boreal_permafrost", 3923, 7, 41, 83),
)

function write_coverage_grid(path; sites = SITE_IDENTITIES)
    open(path, "w") do io
        println(
            io,
            "ijcam,lat,lon,ivt_igbp,ist,iso,landarea,Ndep,Nfix,Pwea,Pdust,doyP1,doyP2,doyP3,doyP4,Phase(1),ivcasa,ilat,ilon",
        )
        for (_, cell_id, pft, grid_i, grid_j) in sites
            println(
                io,
                "$cell_id,0.0,0.0,$pft,1,1,1.0,0.0,0.0,0.0,0.0,-99,-99,-99,-99,-99,-99,$grid_j,$grid_i",
            )
        end
    end
    return path
end

function write_meteorology(path)
    NCDatasets.NCDataset(path, "c") do dataset
        NCDatasets.defDim(dataset, "lat", 96)
        NCDatasets.defDim(dataset, "lon", 144)
        cellid = NCDatasets.defVar(dataset, "cellid", Int32, ("lat", "lon"))
        missing =
            NCDatasets.defVar(dataset, "cellMissing", Int32, ("lat", "lon"))
        landfrac =
            NCDatasets.defVar(dataset, "landfrac", Float64, ("lat", "lon"))
        cellid[:, :] .= 0
        missing[:, :] .= 1
        landfrac[:, :] .= 0
        for (_, cell_id, _, grid_i, grid_j) in SITE_IDENTITIES
            cellid[grid_j, grid_i] = cell_id
            missing[grid_j, grid_i] = 0
            landfrac[grid_j, grid_i] = 1
        end
    end
    return path
end

function write_packed_meteorology(
    path;
    cell_ids = collect(getindex.(SITE_IDENTITIES, 2)),
)
    NCDatasets.NCDataset(path, "c") do dataset
        NCDatasets.defDim(dataset, "cell", length(cell_ids))
        NCDatasets.defVar(dataset, "cellid", Int32, ("cell",))[:] = cell_ids
        NCDatasets.defVar(dataset, "cellMissing", Int32, ("cell",))[:] .= 0
        NCDatasets.defVar(dataset, "landfrac", Float64, ("cell",))[:] .= 1
    end
    return path
end

function write_production_config(
    path,
    directory;
    grid = joinpath(directory, "grid.csv"),
    checkpoint_sha = nothing,
    checkpoints = nothing,
    meteorology = nothing,
)
    provider = joinpath(directory, "provider.jl")
    write(provider, "(; build_site = identity)\n")
    isnothing(meteorology) && (
        meteorology =
            write_meteorology(joinpath(directory, "met_1901_1901.nc"))
    )
    sites = Dict{String, Any}[]
    for (site_id, cell_id, pft, grid_i, grid_j) in SITE_IDENTITIES
        checkpoint = if isnothing(checkpoints)
            checkpoint_path = joinpath(directory, "$site_id.hdf5")
            write(checkpoint_path, "validated checkpoint for $site_id\n")
            checkpoint_path
        else
            checkpoints[site_id]
        end
        actual_checkpoint_sha = CASALitterTapeProduction.sha256sum(checkpoint)
        push!(
            sites,
            Dict(
                "id" => site_id,
                "cell_id" => cell_id,
                "pft" => pft,
                "grid_i" => grid_i,
                "grid_j" => grid_j,
                "coverage_grid" => Dict(
                    "path" => grid,
                    "sha256" => CASALitterTapeProduction.sha256sum(grid),
                ),
                "checkpoint" => Dict(
                    "path" => checkpoint,
                    "sha256" =>
                        isnothing(checkpoint_sha) ? actual_checkpoint_sha :
                        checkpoint_sha,
                ),
                "forcing" => [
                    Dict(
                        "role" => "meteorology",
                        "path" => meteorology,
                        "sha256" =>
                            CASALitterTapeProduction.sha256sum(meteorology),
                    ),
                ],
            ),
        )
    end
    config = Dict(
        "schema" => "climaland-casa-clm5bgc-litter-tape-production",
        "schema_version" => 1,
        "provider" => Dict(
            "path" => provider,
            "sha256" => CASALitterTapeProduction.sha256sum(provider),
        ),
        "output_directory" => joinpath(directory, "output"),
        "nsteps" => 2,
        "calendar_alignment" => "CASA day-of-year 1 and CLM timestep zero; no-leap calendar",
        "site" => sites,
    )
    open(path, "w") do io
        TOML.print(io, config; sorted = true)
    end
    return path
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

function checkpoint_for_site(directory, site_index)
    model = fixed_interval_casa_model()
    Y, _, _ = ClimaLand.initialize(model)
    values = (0.09, 0.37, 0.14, 0.0) .* (1 + site_index / 10)
    for (name, value) in zip(ClimaLand.prognostic_vars(model), values)
        getproperty(Y.casa_plant, name) .= value
    end
    checkpoint_directory = joinpath(directory, "checkpoint_$site_index")
    mkpath(checkpoint_directory)
    ClimaLand.save_checkpoint(Y, 0.0, checkpoint_directory; model)
    return (;
        path = only(
            filter(
                endswith(".hdf5"),
                readdir(checkpoint_directory; join = true),
            ),
        ),
        model,
    )
end

@testset "production CASA assets require exact four-site coverage" begin
    mktempdir() do directory
        grid = write_coverage_grid(joinpath(directory, "grid.csv"))
        config_path = write_production_config(
            joinpath(directory, "production.toml"),
            directory;
            grid,
        )
        config = load_production_config(config_path)
        @test getproperty.(config.sites, :site_id) ==
              collect(first.(SITE_IDENTITIES))
        @test validate_production_assets(config) === nothing
        @test main(["--check-assets", "--config", config_path]) == 0

        representative_grid = write_coverage_grid(
            joinpath(directory, "representative.csv");
            sites = (("unrelated", 51, 17, 1, 1),),
        )
        missing_path = write_production_config(
            joinpath(directory, "missing.toml"),
            directory;
            grid = representative_grid,
        )
        error = try
            validate_production_assets(load_production_config(missing_path))
            nothing
        catch exception
            exception
        end
        @test error isa ArgumentError
        @test occursin("cell 10630", sprint(showerror, error))
        @test occursin("temperate_freezethaw", sprint(showerror, error))

        mismatch_path = write_production_config(
            joinpath(directory, "mismatch.toml"),
            directory;
            grid,
            checkpoint_sha = repeat("0", 64),
        )
        @test_throws ArgumentError validate_production_assets(
            load_production_config(mismatch_path),
        )
    end
end

@testset "production CASA assets accept exact packed-cell forcing" begin
    mktempdir() do directory
        grid = write_coverage_grid(joinpath(directory, "grid.csv"))
        packed = write_packed_meteorology(joinpath(directory, "packed.nc"))
        config_path = write_production_config(
            joinpath(directory, "packed.toml"),
            directory;
            grid,
            meteorology = packed,
        )
        @test validate_production_assets(
            load_production_config(config_path),
        ) === nothing

        cell_ids = collect(getindex.(SITE_IDENTITIES, 2))
        duplicate = write_packed_meteorology(
            joinpath(directory, "duplicate.nc");
            cell_ids = [first(cell_ids); cell_ids],
        )
        duplicate_path = write_production_config(
            joinpath(directory, "duplicate.toml"),
            directory;
            grid,
            meteorology = duplicate,
        )
        @test_throws ArgumentError validate_production_assets(
            load_production_config(duplicate_path),
        )

        missing = write_packed_meteorology(
            joinpath(directory, "missing-cell.nc");
            cell_ids = [999; cell_ids[2:end]],
        )
        missing_path = write_production_config(
            joinpath(directory, "missing-cell.toml"),
            directory;
            grid,
            meteorology = missing,
        )
        @test_throws ArgumentError validate_production_assets(
            load_production_config(missing_path),
        )
    end
end

@testset "production loads provider callbacks across world age" begin
    mktempdir() do directory
        provider_path = joinpath(directory, "dynamic_provider.jl")
        write(
            provider_path,
            """
            updates = Int[]
            closed = Ref(false)
            (; updates, closed, build_site = site -> (;
                model = site,
                adapter = nothing,
                layer_geometry = "dynamic-provider-test",
                update_daily_forcing! = day -> push!(updates, day),
                close! = () -> (closed[] = true),
            ))
            """,
        )
        provider = Base.include(CASALitterTapeProduction, provider_path)
        site = (; site_id = "dynamic")
        setup = CASALitterTapeProduction.provider_site(provider, site)
        callback = held_daily_forcing!(setup.update_daily_forcing!)
        callback(0.0)
        Base.invokelatest(setup.close!)
        @test provider.updates == [1]
        @test provider.closed[]
        @test setup.model == site
    end
end
@testset "production CASA forcing is held for each no-leap day" begin
    updates = Int[]
    callback = held_daily_forcing!(day -> push!(updates, day))
    foreach(callback, (0.0, 1800.0, 84600.0, 86400.0, 88200.0))
    @test updates == [1, 2]
    @test_throws ArgumentError callback(-1800.0)
    @test_throws ArgumentError callback(365 * 86400.0)
end

@testset "production CLI seam generates a deterministic four-site bundle" begin
    mktempdir() do directory
        grid = write_coverage_grid(joinpath(directory, "grid.csv"))
        checkpoint_records = Dict(
            site_id => checkpoint_for_site(directory, index) for
            (index, (site_id, _, _, _, _)) in enumerate(SITE_IDENTITIES)
        )
        checkpoints = Dict(
            site_id => record.path for (site_id, record) in checkpoint_records
        )
        config_path = write_production_config(
            joinpath(directory, "production.toml"),
            directory;
            grid,
            checkpoints,
        )
        config = load_production_config(config_path)
        forcing_updates =
            Dict(site_id => Int[] for site_id in first.(SITE_IDENTITIES))
        closes = Dict(site_id => 0 for site_id in first.(SITE_IDENTITIES))
        provider = (;
            build_site = site -> (;
                model = checkpoint_records[site.site_id].model,
                adapter = synthetic_litter_adapter(),
                layer_geometry = "synthetic-three-layer-column",
                update_daily_forcing! = day ->
                    push!(forcing_updates[site.site_id], day),
                close! = () -> closes[site.site_id] += 1,
            ),
        )

        manifest_path = generate_production_bundle(config; provider)
        report =
            CASALitterTapeProduction.CASALitterTape.validate_litter_tape_bundle(
                manifest_path,
            )
        @test report.valid
        manifest = TOML.parsefile(manifest_path)
        @test manifest["provenance_scope"] == "site"
        @test getindex.(manifest["site"], "cell_id") ==
              collect(getindex.(SITE_IDENTITIES, 2))
        @test all(values(forcing_updates)) do updates
            updates == [1]
        end
        @test all(==(1), values(closes))
        first_hash = CASALitterTapeProduction.sha256sum(manifest_path)
        first_tape_hashes = getindex.(manifest["site"], "sha256")

        empty!.(values(forcing_updates))
        second_manifest_path = generate_production_bundle(config; provider)
        second_manifest = TOML.parsefile(second_manifest_path)
        @test CASALitterTapeProduction.sha256sum(second_manifest_path) ==
              first_hash
        @test getindex.(second_manifest["site"], "sha256") == first_tape_hashes
        @test all(==([1]), values(forcing_updates))
        @test all(==(2), values(closes))
    end
end
