import ClimaComms
ClimaComms.@import_required_backends
import NCDatasets
import TOML

using ClimaLand

include(joinpath(@__DIR__, "workflow.jl"))
include(joinpath(@__DIR__, "../scripts/casa_litter_tape.jl"))

using .CASACLM5BGCHybridAnnual
using .CASALitterTape

const ANNUAL_BUNDLE_ENV = "CLIMALAND_CASA_CLM5BGC_ANNUAL_BUNDLE"
const ANNUAL_LITTER_ENV = "CLIMALAND_CASA_CLM5BGC_ANNUAL_LITTER_MANIFEST"
const ANNUAL_GATE_ENV = "CLIMALAND_CASA_CLM5BGC_TEN_DAY_GATE"
const ANNUAL_PROVIDER_ENV = "CLIMALAND_CASA_CLM5BGC_ANNUAL_PROVIDER"
const ANNUAL_OUTPUT_ENV = "CLIMALAND_CASA_CLM5BGC_ANNUAL_OUTPUT"
const ANNUAL_PYTHON_ENV = "CLIMALAND_CASA_CLM5BGC_PYTHON"
const CLM_POOL_NAMES =
    ("LITR1", "LITR2", "LITR3", "CWD", "SOIL1", "SOIL2", "SOIL3")
const POOL_VARIABLES = Symbol.(POOL_NAMES)
const PlantCASA = ClimaLand.Vegetation.CASA

function required_environment(name)
    value = get(ENV, name, "")
    isempty(value) &&
        error("required annual hybrid environment variable $name is unset")
    return abspath(value)
end

function canonical_variable(dataset, name, dimensions; raw = false)
    variable = dataset[name]
    actual = String.(NCDatasets.dimnames(variable))
    Set(actual) == Set(dimensions) && length(actual) == length(dimensions) ||
        error("$name dimensions are $(Tuple(actual)); expected $dimensions")
    permutation =
        map(dimension -> only(findall(==(dimension), actual)), dimensions)
    stored = raw ? variable.var[:] : Array(variable)
    values = Float64.(NCDatasets.nomissing(stored))
    return permutedims(values, permutation)
end

function columns_directory(bundle)
    nested = joinpath(bundle, "columns")
    return isdir(nested) ? nested : bundle
end

function history_paths(bundle, site)
    directory = columns_directory(bundle)
    paths = map(0:364) do day
        path = joinpath(directory, "clm5bgcref_$(site).h1.$(lpad(day, 3, '0')).nc")
        isfile(path) || error("annual reference file is missing: $path")
        path
    end
    return paths
end

function tape_path_for_site(manifest_path, site)
    manifest = TOML.parsefile(manifest_path)
    record = only(filter(item -> item["id"] == site, manifest["site"]))
    path = normpath(joinpath(dirname(manifest_path), record["tape"]))
    CASALitterTape.sha256sum(path) == lowercase(record["sha256"]) ||
        error("annual CASA tape checksum mismatch for $site")
    return path
end

function validated_casa_site_provenance(manifest_path, receipt)
    manifest = TOML.parsefile(manifest_path)
    scope = get(manifest, "provenance_scope", "shared")
    receipt["casa_provenance_scope"] == scope || error(
        "annual receipt CASA provenance scope differs from the litter manifest",
    )
    return map(manifest["site"]) do record
        site = record["id"]
        provenance =
            scope == "shared" ? manifest["provenance"] : record["provenance"]
        checkpoint = provenance["initial_checkpoint"]
        checkpoint["source"] ==
        receipt["casa_initial_checkpoint_source_$site"] ||
            error("$site CASA checkpoint source changed after validation")
        lowercase(checkpoint["sha256"]) ==
        receipt["casa_initial_checkpoint_sha256_$site"] ||
            error("$site CASA checkpoint checksum changed after validation")
        Dict(
            "site" => site,
            "initial_checkpoint" => Dict(
                "source" => checkpoint["source"],
                "sha256" => lowercase(checkpoint["sha256"]),
            ),
            "forcing" => [
                Dict(
                    "source" => item["source"],
                    "sha256" => lowercase(item["sha256"]),
                ) for item in provenance["forcing"]
            ],
            "calendar_alignment" => provenance["calendar_alignment"],
        )
    end
end

function load_tape(manifest_path, site)
    path = tape_path_for_site(manifest_path, site)
    return NCDatasets.NCDataset(path) do dataset
        thickness = canonical_variable(dataset, "layer_thickness", ("layer",))
        time = canonical_variable(dataset, "time", ("time",); raw = true)
        transported = canonical_variable(
            dataset,
            "transported_carbon_input",
            ("layer", "pool", "time"),
        )
        direct = canonical_variable(
            dataset,
            "direct_carbon_input",
            ("layer", "pool", "time"),
        )
        time == collect(1800.0:1800.0:(365 * 86400.0)) ||
            error("annual CASA tape does not cover one contiguous no-leap year")
        all(iszero, direct) || error("annual CASA direct input is not zero")
        return (; path, thickness, transported)
    end
end

function natural_column(dataset)
    values = NCDatasets.nomissing(dataset["cols1d_itype_lunit"][:], -9999)
    return only(findall(==(1), values))
end

function layer_time(dataset, name, layer_dimension, layers, column)
    values =
        canonical_variable(dataset, name, ("time", layer_dimension, "column"))
    return permutedims(values[:, 1:layers, column])
end

function load_annual_fixture(bundle, litter_manifest, site)
    tape = load_tape(litter_manifest, site)
    layers = length(tape.thickness)
    records = 365 * 48
    reference_pools = zeros(Float64, length(POOL_NAMES), layers, records)
    reference_respiration = zeros(Float64, layers, records)
    soil_temperature = similar(reference_respiration)
    soil_matric_potential = similar(reference_respiration)
    anoxia = similar(reference_respiration)
    immobilization_fraction = similar(reference_respiration)
    sand_fraction = similar(reference_respiration)
    diffusivity = zeros(Float64, layers + 1, records)

    for (day, path) in enumerate(history_paths(bundle, site))
        destination = ((day - 1) * 48 + 1):(day * 48)
        NCDatasets.NCDataset(path) do dataset
            column = natural_column(dataset)
            for (pool, name) in enumerate(CLM_POOL_NAMES)
                reference_pools[pool, :, destination] .=
                    layer_time(
                        dataset,
                        name * "C_vr",
                        "levsoi",
                        layers,
                        column,
                    ) ./ 1000
                output_transport =
                    layer_time(
                        dataset,
                        name * "C_EXT_TRANSP_vr",
                        "levsoi",
                        layers,
                        column,
                    ) ./ 1000
                expected_transport = tape.transported[:, pool, destination]
                isapprox(
                    output_transport,
                    expected_transport;
                    rtol = 64eps(Float64),
                    atol = 0,
                ) || error(
                    "$site day $day transported boundary differs from CASA tape",
                )
                direct = layer_time(
                    dataset,
                    name * "C_EXT_DIRECT_vr",
                    "levsoi",
                    layers,
                    column,
                )
                all(iszero, direct) ||
                    error("$site day $day reference direct input is not zero")
            end
            reference_respiration[:, destination] .=
                layer_time(dataset, "HR_vr", "levsoi", layers, column) ./ 1000
            soil_temperature[:, destination] .= reverse(
                layer_time(dataset, "TSOI", "levgrnd", layers, column);
                dims = 1,
            )
            soil_matric_potential[:, destination] .= reverse(
                layer_time(dataset, "SOILPSI", "levgrnd", layers, column);
                dims = 1,
            )
            anoxia[:, destination] .= reverse(
                layer_time(dataset, "O_SCALAR", "levsoi", layers, column);
                dims = 1,
            )
            immobilization_fraction[:, destination] .= reverse(
                layer_time(dataset, "FPI_vr", "levdcmp", layers, column);
                dims = 1,
            )
            sand_fraction[:, destination] .= reverse(
                layer_time(dataset, "PCT_SAND_vr", "levsoi", layers, column);
                dims = 1,
            )
            diffusivity[:, destination] .= layer_time(
                dataset,
                "SOM_DIFFUS_COEF",
                "levdcmp",
                layers + 1,
                column,
            )
        end
    end
    return (;
        site = Symbol(site),
        tape_path = tape.path,
        thickness = tape.thickness,
        transported = tape.transported,
        reference_pools,
        reference_respiration,
        soil_temperature,
        soil_matric_potential,
        anoxia,
        immobilization_fraction,
        sand_fraction,
        diffusivity,
    )
end

function advance_euler!(Y, dY, model, dt)
    for component in ClimaLand.land_components(model)
        component_model = getproperty(model, component)
        state = getproperty(Y, component)
        tendency = getproperty(dY, component)
        for variable in ClimaLand.prognostic_vars(component_model)
            state_field = getproperty(state, variable)
            tendency_field = getproperty(tendency, variable)
            @. state_field += dt * tendency_field
        end
    end
    return Y
end

pool_vector_field_matrix(field) =
    reshape(Array(parent(field)), :, length(POOL_NAMES))

function soil_inventory(model, Y)
    thickness = model.clm5bgc_soil.geometry.thickness
    return sum(
        sum(
            reverse(
                vec(Array(parent(getproperty(Y.clm5bgc_soil, variable)))),
            ) .* thickness,
        ) for variable in POOL_VARIABLES
    )
end

function column_rate(model, field)
    values = reverse(vec(Array(parent(field))))
    return sum(values .* model.clm5bgc_soil.geometry.thickness)
end

function assert_driver(field, expected, label)
    actual = vec(Array(parent(field)))
    isapprox(actual, expected; rtol = 64eps(Float64), atol = 64eps(Float64)) ||
        error("annual integrated $label differs from the validated driver")
end

invoke_provider_callback(callback, arguments...) =
    Base.invokelatest(callback, arguments...)

function load_provider(path)
    module_container = Module(gensym(:CASACLM5BGCAnnualProvider))
    Base.include(module_container, path)
    Base.invokelatest(isdefined, module_container, :annual_hybrid_site_setup) ||
        error(
            "annual provider must define annual_hybrid_site_setup(site, fixture)",
        )
    setup =
        Base.invokelatest(getfield, module_container, :annual_hybrid_site_setup)
    return (site, fixture) -> invoke_provider_callback(setup, site, fixture)
end

function close_provider_setup!(setup)
    hasproperty(setup, :close!) || return nothing
    invoke_provider_callback(setup.close!)
    return nothing
end

function run_annual_site(setup, fixture, receipt)
    for property in (
        :model,
        :initialize_state!,
        :set_record!,
        :accepted_restart_sha256,
        :casa_initial_checkpoint_sha256,
        :independent_casa_source,
    )
        hasproperty(setup, property) ||
            error("annual_hybrid_site_setup must define `$property`")
    end
    lowercase(String(setup.accepted_restart_sha256)) ==
    receipt["accepted_restart_sha256"] || error(
        "annual provider does not initialize from the accepted ten-day restart",
    )
    site = String(fixture.site)
    lowercase(String(setup.casa_initial_checkpoint_sha256)) ==
    receipt["casa_initial_checkpoint_sha256_$site"] || error(
        "annual provider CASA checkpoint differs from the validated litter tape",
    )
    setup.independent_casa_source == receipt["independent_casa_source"] ||
        error("annual provider CASA source differs from the validated manifest")
    model = setup.model
    model isa ClimaLand.CASAPlantCLM5BGCSoilModel ||
        error("annual provider must return a public CASAPlantCLM5BGCSoilModel")
    PlantCASA.transition_interval(model.casa_plant.temporal_mode) == 1800 ||
        error("annual hybrid model must use CASA FixedInterval(1800)")
    model.clm5bgc_soil.geometry.thickness == fixture.thickness ||
        error("annual hybrid model geometry differs from the CASA tape")

    Y, p, _ = ClimaLand.initialize(model)
    invoke_provider_callback(setup.initialize_state!, Y)
    invoke_provider_callback(setup.set_record!, 1)
    ClimaLand.make_set_initial_cache(model)(p, Y, 0.0)
    tendency! = ClimaLand.make_exp_tendency(model)
    dY = similar(Y)
    layers = length(fixture.thickness)
    records = 365 * 48
    actual_pools = zeros(Float64, length(POOL_NAMES), layers, records)
    actual_respiration = zeros(Float64, layers, records)
    budget_residuals = zeros(Float64, length(BUDGET_NAMES), records)
    initial_soil_inventory = soil_inventory(model, Y)
    supplied = 0.0
    respired = 0.0

    for record in 1:records
        invoke_provider_callback(setup.set_record!, record)
        tendency!(dY, Y, p, (record - 1) * 1800.0)
        actual_input =
            pool_vector_field_matrix(p.clm5bgc_soil.transported_carbon_input)
        expected_input = reverse(fixture.transported[:, :, record]; dims = 1)
        isapprox(
            actual_input,
            expected_input;
            rtol = 64eps(Float64),
            atol = 0,
        ) ||
            error("annual integrated litter boundary differs at record $record")
        all(iszero, Array(parent(p.clm5bgc_soil.direct_carbon_input))) ||
            error("annual integrated direct input is nonzero at record $record")
        assert_driver(
            p.clm5bgc_soil.soil_temperature,
            fixture.soil_temperature[:, record],
            "soil temperature",
        )
        assert_driver(
            p.clm5bgc_soil.soil_matric_potential,
            fixture.soil_matric_potential[:, record],
            "soil matric potential",
        )
        assert_driver(
            p.clm5bgc_soil.anoxia_modifier,
            fixture.anoxia[:, record],
            "anoxia modifier",
        )
        assert_driver(
            p.clm5bgc_soil.immobilization_fraction,
            fixture.immobilization_fraction[:, record],
            "immobilization fraction",
        )
        assert_driver(
            p.clm5bgc_soil.sand_fraction,
            fixture.sand_fraction[:, record],
            "sand fraction",
        )
        actual_diffusivity =
            ClimaLand.Soil.Biogeochemistry.CLM5BGC.driven_layer_diffusivity(
                model.clm5bgc_soil,
                (record - 1) * 1800.0,
            )
        isapprox(
            actual_diffusivity,
            fixture.diffusivity[:, record];
            rtol = 64eps(Float64),
            atol = 64eps(Float64),
        ) || error(
            "annual integrated soil organic matter diffusivity differs from the validated driver",
        )
        budget_residuals[:, record] .= (
            p.casa_plant_carbon_budget_residual[],
            p.clm5bgc_soil_carbon_budget_residual[],
            p.coupled_carbon_budget_residual[],
        )
        actual_respiration[:, record] .= reverse(
            vec(Array(parent(p.clm5bgc_soil.heterotrophic_respiration))),
        )
        supplied += 1800.0 * sum(p.clm5bgc_surface_input[])
        respired +=
            1800.0 *
            column_rate(model, p.clm5bgc_soil.heterotrophic_respiration)
        advance_euler!(Y, dY, model, 1800.0)
        for (pool, variable) in enumerate(POOL_VARIABLES)
            actual_pools[pool, :, record] .= reverse(
                vec(Array(parent(getproperty(Y.clm5bgc_soil, variable)))),
            )
        end
    end
    final_soil_inventory = soil_inventory(model, Y)
    truncation = column_rate(model, Y.clm5bgc_soil.c_truncation)
    raw_soil_budget_residual =
        initial_soil_inventory + supplied - respired - truncation -
        final_soil_inventory
    return AnnualSiteSeries(
        String(fixture.site),
        fixture.thickness,
        actual_pools,
        fixture.reference_pools,
        actual_respiration,
        fixture.reference_respiration,
        fixture.transported,
        budget_residuals,
        raw_soil_budget_residual,
    )
end

function validate_external_inputs(bundle, litter_manifest, gate, output)
    receipt = joinpath(output, "validated_annual_input_receipt.toml")
    validator = joinpath(@__DIR__, "validate_inputs.py")
    python = get(ENV, ANNUAL_PYTHON_ENV, "python3")
    run(
        `$python $validator --gate $gate --annual-bundle $bundle --litter-manifest $litter_manifest --receipt $receipt`,
    )
    values = TOML.parsefile(receipt)
    values["schema"] ==
    "climaland-casa-clm5bgc-hybrid-annual-input-receipt-v1" ||
        error("annual input validator returned an unexpected receipt")
    for (path_key, sha_key) in (
        ("annual_manifest_path", "annual_manifest_sha256"),
        ("litter_manifest_path", "litter_manifest_sha256"),
        ("gate_report_path", "gate_report_sha256"),
    )
        CASACLM5BGCHybridAnnual.sha256sum(values[path_key]) ==
        values[sha_key] ||
            error("validated annual input changed after validation")
    end
    return receipt, values
end

function main()
    bundle = required_environment(ANNUAL_BUNDLE_ENV)
    litter_manifest = required_environment(ANNUAL_LITTER_ENV)
    gate = required_environment(ANNUAL_GATE_ENV)
    provider_path = required_environment(ANNUAL_PROVIDER_ENV)
    output = required_environment(ANNUAL_OUTPUT_ENV)
    mkpath(output)
    receipt_path, receipt =
        validate_external_inputs(bundle, litter_manifest, gate, output)
    litter_validation =
        CASALitterTape.validate_litter_tape_bundle(litter_manifest)
    litter_validation.valid || error(
        "annual CASA litter bundle is invalid: $(join(litter_validation.errors, "; "))",
    )
    annual_hybrid_site_setup = load_provider(provider_path)
    series = map(REFERENCE_SITES) do site
        fixture = load_annual_fixture(bundle, litter_manifest, site)
        setup = annual_hybrid_site_setup(Symbol(site), fixture)
        result = try
            invoke_provider_callback(run_annual_site, setup, fixture, receipt)
        finally
            close_provider_setup!(setup)
        end
        annual_acceptance(result).accepted ||
            error("annual hybrid parity envelopes failed for $site")
        result
    end
    report_path = write_annual_report(
        output,
        series;
        annual_manifest_path = receipt["annual_manifest_path"],
        litter_manifest_path = receipt["litter_manifest_path"],
        gate_report_path = receipt["gate_report_path"],
        input_receipt_path = receipt_path,
        restart_sha256 = receipt["accepted_restart_sha256"],
        casa_site_provenance = validated_casa_site_provenance(
            litter_manifest,
            receipt,
        ),
        forcing_provenance_path = normpath(
            joinpath(bundle, receipt["forcing_provenance_source"]),
        ),
        forcing_provenance_sha256 = receipt["forcing_provenance_sha256"],
        reference_run_provenance_path = normpath(
            joinpath(bundle, receipt["reference_run_provenance_source"]),
        ),
        reference_run_provenance_sha256 = receipt["reference_run_provenance_sha256"],
        independent_casa_source = receipt["independent_casa_source"],
    )
    println(report_path)
end

abspath(PROGRAM_FILE) == abspath(@__FILE__) && main()
