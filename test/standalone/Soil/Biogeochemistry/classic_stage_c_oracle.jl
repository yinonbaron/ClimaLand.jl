using SHA
using TOML
using Test
using ClimaLand.Soil.Biogeochemistry

const CLASSIC = Biogeochemistry.CLASSIC
const ORACLE_DIRECTORY =
    joinpath(@__DIR__, "fixtures", "classic_stage_c_micro_oracle_v2")
const ORACLE_PATH = joinpath(ORACLE_DIRECTORY, "oracle.fixture")
const BRANCH_ORACLE_DIRECTORY =
    joinpath(@__DIR__, "fixtures", "classic_stage_c_branch_oracle_v2")
function oracle_records(path)
    lines = readlines(path)
    @test lines[1] == "schema classic_stage_c_micro_oracle_v2"
    @test lines[2] == "fixture one_tile_twenty_layer_bog_sphagnum_one_day"
    records = Dict{Tuple{String, Int, Int, Int}, Real}()
    for line in lines[6:end]
        columns = split(line)
        name = columns[1]
        key = (
            name,
            parse(Int, columns[2]),
            parse(Int, columns[3]),
            parse(Int, columns[4]),
        )
        @test !haskey(records, key)
        if length(columns) == 6
            value = parse(Float64, columns[5])
            @test reinterpret(UInt64, value) ==
                  parse(UInt64, columns[6]; base = 16)
            records[key] = value
        else
            @test name in ("input.isand", "input.sort")
            records[key] = parse(Int32, columns[5])
        end
    end
    @test length(records) == 3097
    return records
end

function oracle_array(records, name, dimensions, ::Type{T} = Float64) where {T}
    values = zeros(T, dimensions)
    assigned = falses(dimensions)
    for ((field, i, j, k), value) in records
        field == name || continue
        indices = if length(dimensions) == 1
            (i != 0 ? i : j != 0 ? j : k,)
        elseif length(dimensions) == 2
            (i, j != 0 ? j : k)
        else
            (i, j, k)
        end
        all(index -> index > 0, indices) || continue
        all(
            position -> indices[position] <= dimensions[position],
            eachindex(indices),
        ) || continue
        values[indices...] = T(value)
        assigned[indices...] = true
    end
    all(assigned) || error("oracle field $name does not fill shape $dimensions")
    return values
end

function oracle_scalar(records, name)
    key = (name, 0, 0, 0)
    haskey(records, key) || error("oracle field $name is not scalar")
    return Float64(records[key])
end

float_bits(values) = collect(reinterpret(UInt64, vec(values)))

function nonnegative_ulp_report(actual, expected)
    size(actual) == size(expected) || error("ULP comparison shape differs")
    all(isfinite, actual) && all(isfinite, expected) ||
        error("ULP comparison requires finite values")
    all(value -> value >= 0, actual) && all(value -> value >= 0, expected) ||
        error("ULP comparison requires nonnegative values")
    differences =
        abs.(Int128.(float_bits(actual)) .- Int128.(float_bits(expected)))
    return (
        mismatch_count = count(!iszero, differences),
        maximum_ulps = maximum(differences),
    )
end

const VECTOR_MATH_ULP_ENVELOPE = (
    ltresveg = (mismatch_count = 14, maximum_ulps = 5),
    scresveg = (mismatch_count = 4, maximum_ulps = 4),
    humtrsvg = (mismatch_count = 14, maximum_ulps = 6),
)

function stage_c_oracle_fixture(
    records;
    peatland_type = Int32(1),
    moss_type = Int32(1),
    active_layer = zeros(Float64, 1),
    parameter_delzw = fill(9.0, 1, 20),
    cryodiffus = 0.0,
    biodiffus = 0.0,
    static_peat_depth = Int32(1),
)
    shared_shape = (1, 13, 20)
    layer_shape = (1, 20)
    shared_pools = CLASSIC.CLASSICState(
        oracle_array(records, "pre.litrmass", shared_shape),
        oracle_array(records, "pre.soilcmas", shared_shape),
    )
    peat_moss = CLASSIC.CLASSICPeatMossCarbonState(
        oracle_array(records, "pre.Cmossmas", (1,)),
        oracle_array(records, "pre.litrmsmoss", layer_shape),
        oracle_array(records, "pre.peatSoilC", (1,)),
        oracle_array(records, "pre.upMossSoilC", layer_shape),
    )
    geometry = CLASSIC.CLASSICPeatGeometryState(
        oracle_array(records, "static.peatdep", (1,)),
        oracle_array(records, "static.delzw", layer_shape),
        oracle_array(records, "static.soildpth", (1,)),
    )
    state = CLASSIC.CLASSICStageCState(shared_pools, peat_moss, geometry)

    stage_b_parameters = CLASSIC.CLASSICParameters(;
        thpor = oracle_array(records, "input.thpor", layer_shape),
        psisat = oracle_array(records, "input.psisat", layer_shape),
        bi = oracle_array(records, "input.bi", layer_shape),
        isand = oracle_array(records, "input.isand", layer_shape, Int32),
        zbotw = oracle_array(records, "static.zbotw", layer_shape),
        zbot = oracle_array(records, "static.zbot", (20,)),
        delzw = parameter_delzw,
        sort = oracle_array(records, "input.sort", (12,), Int32),
        bsratelt = oracle_array(records, "parameter.bsratelt", (15,)),
        bsratesc = oracle_array(records, "parameter.bsratesc", (15,)),
        humicfac = oracle_array(records, "parameter.humicfac", (15,)),
        bsratelt_g = oracle_scalar(records, "parameter.bsratelt_g"),
        bsratesc_g = oracle_scalar(records, "parameter.bsratesc_g"),
        humicfac_bg = oracle_scalar(records, "parameter.humicfac_bg"),
        tanhq10 = oracle_array(records, "parameter.tanhq10", (4,)),
        deltat = 1.0,
        tfrez = 273.16,
        zero = 1.0e-20,
        tcrit = oracle_scalar(records, "parameter.tcrit"),
        frozered = oracle_scalar(records, "parameter.frozered"),
        r_depthredu = oracle_scalar(records, "parameter.r_depthredu"),
        cryodiffus,
        biodiffus,
        kterm = 3.0,
        spinfast = Int32(1),
        turbation_on = true,
    )
    parameters = CLASSIC.CLASSICStageCParameters(
        stage_b_parameters,
        oracle_array(records, "parameter.bsratesc_peat", (15,)),
        oracle_array(records, "parameter.bsratelt_moss", (2,)),
        oracle_array(records, "parameter.bsratesc_moss", (2,)),
        oracle_array(records, "parameter.humicfacmoss", (2,)),
        oracle_array(records, "parameter.rmortmoss", (2,)),
        oracle_scalar(records, "parameter.dctmin"),
        static_peat_depth,
        Int32[peatland_type],
        Int32[moss_type],
    )

    transfer = CLASSIC.StageBTransfer(
        zeros(Float64, shared_shape),
        zeros(Float64, shared_shape),
    )
    stage_b_forcing = CLASSIC.CLASSICForcing(;
        tbar = oracle_array(records, "input.tbar", layer_shape),
        thliq = oracle_array(records, "input.thliq", layer_shape),
        thice = oracle_array(records, "input.thice", layer_shape),
        fcancmx = oracle_array(records, "input.fcancmx", (1, 12)),
        fg = oracle_array(records, "input.fg", (1,)),
        rmrveg = oracle_array(records, "input.rmrveg", (1, 12)),
        rmr = oracle_array(records, "input.rmr", (1,)),
        max_annual_active_layer = active_layer,
        competition = transfer,
        land_use = transfer,
        harvest = transfer,
        turnover = transfer,
        mortality = transfer,
        disturbance = transfer,
    )
    forcing = CLASSIC.CLASSICStageCForcing(
        stage_b_forcing,
        oracle_array(records, "forcing.wtable", (1,)),
        oracle_array(records, "forcing.nppmosstep", (1,)),
        geometry.permeable_layer_thickness,
        Int32(0),
    )
    return (; state, parameters, forcing)
end

@testset "CLASSIC Stage C fixture provenance is complete" begin
    receipt_path = joinpath(ORACLE_DIRECTORY, "receipt.toml")
    receipt = TOML.parsefile(receipt_path)
    @test receipt["status"] == "fixture_complete"
    @test receipt["source_commit"] == "7dd82c9a48a7c8beb6455a229888c90ba20d8eff"
    @test receipt["synthetic_inputs"] === true
    @test receipt["invented_outputs"] === false
    @test receipt["promotion_status"] == "committed_fixture"
    @test receipt["files"] == Dict(
        "driver" => "stage_c_microdriver.F90",
        "oracle" => "oracle.fixture",
        "validator" => "validate_oracle.jl",
        "validation" => "validation.fixture",
    )
    @test receipt["deterministic_rerun_exact"] === true
    @test receipt["parser_status"] == "pass"
    @test receipt["executable_sha256"] ==
          "768ddd930967de833ea227c32ae500bb090685ff58fd014ccae9e6d6838c4b0f"
    @test receipt["compiler"]["identity"] == "GNU Fortran (GCC) 12.2.0"
    @test receipt["compiler"]["executable_sha256"] ==
          "2aeda92c72cc93b5f72e99d27cef97a792f5f2b68b0eff332677e1634e2a661c"
    @test receipt["compiler"]["flags"] ==
          "-O3 -g -fdefault-real-8 -ffree-line-length-none -fbacktrace " *
          "-ffpe-trap=invalid,zero,overflow -fbounds-check -I objectFiles"

    @test receipt["output_sha256"] == bytes2hex(sha256(read(ORACLE_PATH)))
    @test receipt["driver_sha256"] == bytes2hex(
        sha256(read(joinpath(ORACLE_DIRECTORY, "stage_c_microdriver.F90"))),
    )
    @test receipt["validator_sha256"] == bytes2hex(
        sha256(read(joinpath(ORACLE_DIRECTORY, "validate_oracle.jl"))),
    )
    @test receipt["validation_sha256"] == bytes2hex(
        sha256(read(joinpath(ORACLE_DIRECTORY, "validation.fixture"))),
    )
end

@testset "advance_stage_c matches the pinned Fortran call snapshot" begin
    records = oracle_records(ORACLE_PATH)
    fixture = stage_c_oracle_fixture(records)
    @test fixture.parameters.stage_b.delzw !=
          fixture.state.geometry.permeable_layer_thickness
    @test isdefined(CLASSIC, :advance_stage_c)

    if isdefined(CLASSIC, :advance_stage_c)
        transition = CLASSIC.advance_stage_c(
            fixture.state,
            fixture.parameters,
            fixture.forcing,
        )
        state = transition.state
        audit = transition.audit
        phases = transition.phases
        shared_shape = (1, 13, 20)
        layer_shape = (1, 20)

        @test fixture.state.shared_pools.litrmass ==
              oracle_array(records, "pre.litrmass", shared_shape)
        @test state.shared_pools.litrmass ==
              oracle_array(records, "final.litrmass", shared_shape)
        @test state.shared_pools.soilcmas ==
              oracle_array(records, "final.soilcmas", shared_shape)
        @test state.peat_moss.moss_biomass ==
              oracle_array(records, "final.Cmossmas", (1,))
        @test state.peat_moss.moss_litter ==
              oracle_array(records, "final.litrmsmoss", layer_shape)
        @test state.peat_moss.peat_soil_carbon ==
              oracle_array(records, "final.peatSoilC", (1,))
        @test state.peat_moss.upland_moss_soil_carbon ==
              oracle_array(records, "final.upMossSoilC", layer_shape)
        @test state.geometry.peat_depth ==
              oracle_array(records, "final_geometry.peatdep", (1,))
        @test state.geometry.permeable_layer_thickness ==
              oracle_array(records, "final_geometry.delzw", layer_shape)
        @test state.geometry.soil_depth ==
              oracle_array(records, "final_geometry.soildpth", (1,))

        expected_ltresveg =
            oracle_array(records, "respiration.ltresveg", shared_shape)
        expected_scresveg =
            oracle_array(records, "respiration.scresveg", shared_shape)
        @test nonnegative_ulp_report(
            audit.shared.ltresveg,
            expected_ltresveg,
        ) == VECTOR_MATH_ULP_ENVELOPE.ltresveg
        @test nonnegative_ulp_report(
            audit.shared.scresveg,
            expected_scresveg,
        ) == VECTOR_MATH_ULP_ENVELOPE.scresveg
        @test audit.moss_litter_respiration ==
              oracle_array(records, "respiration.litresmoss", layer_shape)
        @test audit.peat_soil_respiration ==
              oracle_array(records, "respiration.socres_peat", (1,))
        @test audit.upland_moss_soil_respiration ==
              oracle_array(records, "respiration.socres_moss", layer_shape)
        @test audit.oxic_peat_respiration ==
              oracle_array(records, "respiration.resoxic", (1,))
        @test audit.anoxic_peat_respiration ==
              oracle_array(records, "respiration.resanoxic", (1,))
        @test audit.shared.hetrsveg ==
              oracle_array(records, "pool_flux.hetrsveg", (1, 13))
        source_grouped = 0.0
        reassociated = 0.0
        for layer in 1:20
            litter = records[("respiration.ltresveg", 1, 2, layer)]
            soil = records[("respiration.scresveg", 1, 2, layer)]
            source_grouped = (source_grouped + litter) + soil
            reassociated = reassociated + (litter + soil)
        end
        @test reinterpret(UInt64, source_grouped) == 0x3fd1d12f0e3a3532
        @test reinterpret(UInt64, reassociated) == 0x3fd1d12f0e3a3531
        @test reinterpret(UInt64, audit.shared.hetrsveg[1, 2]) ==
              reinterpret(UInt64, source_grouped)
        @test audit.shared.litres ==
              oracle_array(records, "pool_flux.litres", (1,))
        @test audit.shared.socres ==
              oracle_array(records, "pool_flux.socres", (1,))
        @test audit.shared.hetrores ==
              oracle_array(records, "pool_flux.hetrores", (1,))
        @test audit.shared.soilresp ==
              oracle_array(records, "pool_flux.soilresp", (1,))
        @test float_bits(audit.shared.soilresp) ==
              float_bits(oracle_array(records, "pool_flux.soilresp", (1,)))
        @test float_bits(phases.after_pool_update.moss_litter) == float_bits(
            oracle_array(records, "after_pool.litrmsmoss", layer_shape),
        )
        @test float_bits(phases.after_moss_update_biomass) ==
              float_bits(oracle_array(records, "after_moss.Cmossmas", (1,)))
        expected_humtrsvg =
            oracle_array(records, "pool_flux.humtrsvg", shared_shape)
        @test nonnegative_ulp_report(
            audit.shared.humtrsvg,
            expected_humtrsvg,
        ) == VECTOR_MATH_ULP_ENVELOPE.humtrsvg
        @test audit.shared.humiftrs ==
              oracle_array(records, "pool_flux.humiftrs", (1,))
        @test audit.moss_litterfall ==
              oracle_array(records, "pool_flux.litrfallmoss", (1,))
        @test audit.moss_litter_respired_step ==
              oracle_array(records, "pool_flux.ltrestepmoss", layer_shape)
        @test audit.moss_humified_step ==
              oracle_array(records, "pool_flux.humstepmoss", layer_shape)
        @test audit.total_soil_respired_step ==
              oracle_array(records, "pool_flux.socrestep", (1,))
        @test all(iszero, audit.shared.litter_clamp_correction)
        @test all(iszero, audit.shared.soil_clamp_correction)
        @test all(iszero, audit.shared.turbation_litter_delta)
        @test all(iszero, audit.shared.turbation_soil_delta)

        @test phases.shared.after_pre_transfers.litrmass ==
              oracle_array(records, "pre.litrmass", shared_shape)
        @test phases.shared.after_pool_update.litrmass ==
              oracle_array(records, "after_pool.litrmass", shared_shape)
        @test phases.shared.after_pool_update.soilcmas ==
              oracle_array(records, "after_pool.soilcmas", shared_shape)
        @test phases.shared.before_turbation.litrmass ==
              oracle_array(records, "after_pool.litrmass", shared_shape)
        @test phases.after_pool_update.moss_biomass ==
              oracle_array(records, "after_pool.Cmossmas", (1,))
        @test phases.after_pool_update.moss_litter ==
              oracle_array(records, "after_pool.litrmsmoss", layer_shape)
        @test phases.after_pool_update.peat_soil_carbon ==
              oracle_array(records, "after_pool.peatSoilC", (1,))
        @test phases.after_pool_update.upland_moss_soil_carbon ==
              oracle_array(records, "after_pool.upMossSoilC", layer_shape)
        @test phases.after_moss_update_biomass ==
              oracle_array(records, "after_moss.Cmossmas", (1,))
        @test phases.static_peat_reset_correction ==
              oracle_array(records, "final_reset.correction", (1,))
        @test phases.final_geometry.permeable_layer_thickness ==
              oracle_array(records, "final_geometry.delzw", layer_shape)

        pre_total =
            sum(fixture.state.shared_pools.litrmass) +
            sum(fixture.state.shared_pools.soilcmas) +
            sum(fixture.state.peat_moss.moss_biomass) +
            sum(fixture.state.peat_moss.moss_litter) +
            sum(fixture.state.peat_moss.peat_soil_carbon) +
            sum(fixture.state.peat_moss.upland_moss_soil_carbon)
        post_total =
            sum(state.shared_pools.litrmass) +
            sum(state.shared_pools.soilcmas) +
            sum(state.peat_moss.moss_biomass) +
            sum(state.peat_moss.moss_litter) +
            sum(state.peat_moss.peat_soil_carbon) +
            sum(state.peat_moss.upland_moss_soil_carbon)
        conversion =
            fixture.parameters.stage_b.deltat /
            fixture.parameters.stage_b.rate_to_step
        shared_loss =
            conversion *
            (sum(audit.shared.ltresveg) + sum(audit.shared.scresveg))
        specialized_loss =
            sum(audit.moss_litter_respired_step) +
            conversion * sum(audit.peat_soil_respiration) +
            conversion * sum(audit.upland_moss_soil_respiration)
        expected_change =
            only(fixture.forcing.moss_npp) - shared_loss - specialized_loss +
            only(phases.static_peat_reset_correction)
        @test isapprox(
            post_total - pre_total,
            expected_change;
            atol = 2e-13,
            rtol = 0,
        )

        inactive_parameters = CLASSIC.CLASSICStageCParameters(
            fixture.parameters.stage_b,
            fixture.parameters.peat_base_soil_rate,
            fixture.parameters.moss_litter_rate,
            fixture.parameters.moss_soil_rate,
            fixture.parameters.moss_humification,
            fixture.parameters.moss_mortality,
            fixture.parameters.minimum_decomposition_temperature,
            fixture.parameters.static_peat_depth,
            Int32[0],
            Int32[0],
        )
        inactive_forcing = CLASSIC.CLASSICStageCForcing(
            fixture.forcing.stage_b,
            fixture.forcing.water_table,
            [nextfloat(0.0)],
            fixture.forcing.permeable_layer_thickness,
            fixture.forcing.leap_year,
        )
        @test_throws ArgumentError CLASSIC.advance_stage_c(
            fixture.state,
            inactive_parameters,
            inactive_forcing,
        )
    end
end

function branch_oracle_records(path)
    lines = readlines(path)
    @test length(lines) == 4792
    @test lines[1] == "schema classic_stage_c_branch_oracle_v2"
    case_name = split(lines[2])[2]
    records = Dict{Tuple{String, Int, Int, Int}, Real}()
    for line in lines[12:end]
        columns = split(line)
        key = (
            columns[1],
            parse(Int, columns[2]),
            parse(Int, columns[3]),
            parse(Int, columns[4]),
        )
        @test !haskey(records, key)
        if length(columns) == 6
            value = parse(Float64, columns[5])
            @test reinterpret(UInt64, value) ==
                  parse(UInt64, columns[6]; base = 16)
            records[key] = value
        else
            records[key] = parse(Int32, columns[5])
        end
    end
    @test length(records) == 4781
    return case_name, records
end

function branch_oracle_fixture(records)
    return stage_c_oracle_fixture(
        records;
        peatland_type = Int32(records[("input.ipeatland", 1, 0, 0)]),
        moss_type = Int32(records[("input.imoss", 1, 0, 0)]),
        active_layer = oracle_array(records, "input.actlyr", (1,)),
        parameter_delzw = oracle_array(records, "static.delzw", (1, 20)),
        cryodiffus = 1.26873e-6,
        biodiffus = 3.57059e-7,
        static_peat_depth = Int32(records[("input.useStaticPeatDep", 1, 0, 0)]),
    )
end

@testset "CLASSIC Stage C branch fixture provenance is complete" begin
    receipt = TOML.parsefile(joinpath(BRANCH_ORACLE_DIRECTORY, "receipt.toml"))
    @test receipt["status"] == "fixture_complete"
    @test receipt["source_commit"] == "7dd82c9a48a7c8beb6455a229888c90ba20d8eff"
    @test receipt["synthetic_inputs"] === true
    @test receipt["invented_outputs"] === false
    @test receipt["promotion_status"] == "committed_fixture"
    @test receipt["files"] == Dict(
        "audit_manifest" => "audit_manifest.toml",
        "driver" => "stage_c_branch_microdriver.F90",
        "validator" => "validate_oracle.jl",
        "validation" => "validation.fixture",
    )
    @test receipt["deterministic_rerun_exact"] === true
    @test receipt["parser_status"] == "pass"
    @test receipt["compiler"]["identity"] == "GNU Fortran (GCC) 12.2.0"
    @test receipt["executable_sha256"] ==
          "5106e33e469add2a85032b709fa6d3e2e7b2a6cc2ec14ece6c90fdb39dbe0a37"
    @test receipt["compiler"]["executable_sha256"] ==
          "2aeda92c72cc93b5f72e99d27cef97a792f5f2b68b0eff332677e1634e2a661c"
    @test receipt["compiler"]["flags"] ==
          "-O3 -g -fdefault-real-8 -ffree-line-length-none -fbacktrace " *
          "-ffpe-trap=invalid,zero,overflow -fbounds-check -I objectFiles"
    @test receipt["driver_sha256"] == bytes2hex(
        sha256(
            read(
                joinpath(
                    BRANCH_ORACLE_DIRECTORY,
                    "stage_c_branch_microdriver.F90",
                ),
            ),
        ),
    )
    @test receipt["validator_sha256"] == bytes2hex(
        sha256(read(joinpath(BRANCH_ORACLE_DIRECTORY, "validate_oracle.jl"))),
    )
    @test receipt["validation_sha256"] == bytes2hex(
        sha256(read(joinpath(BRANCH_ORACLE_DIRECTORY, "validation.fixture"))),
    )
    for case_name in (
        "dynamic_bog_sphagnum",
        "fen_sphagnum",
        "feather_upland",
        "no_moss_mineral",
    )
        path = joinpath(BRANCH_ORACLE_DIRECTORY, "$case_name.fixture")
        @test receipt["cases"][case_name]["output_file"] == "$case_name.fixture"
        @test receipt["cases"][case_name]["output_sha256"] ==
              bytes2hex(sha256(read(path)))
    end
    manifest_path = joinpath(BRANCH_ORACLE_DIRECTORY, "audit_manifest.toml")
    @test receipt["schema_version"] == 2
    @test receipt["audit_inventory_complete"] === true
    @test receipt["audit_field_count"] == 20
    @test receipt["audit_manifest_sha256"] ==
          bytes2hex(sha256(read(manifest_path)))
    manifest = TOML.parsefile(manifest_path)
    @test manifest["status"] == "complete_inventory"
    @test length(manifest["fields"]) == 20
end

function branch_audit_value(transition, path)
    value = transition
    for field in split(path, ".")
        value = getproperty(value, Symbol(field))
    end
    return value
end

function branch_audit_shape(entry)
    declared = Tuple(entry["shape"])
    if declared == (1, 14, 20)
        return (1, 13, 20)
    end
    return declared
end

function branch_ulp_contract(case_name, source)
    bog_or_fen = case_name in ("dynamic_bog_sphagnum", "fen_sphagnum")
    if source == "respiration.ltresveg"
        return bog_or_fen ?
               (
            (14, 5),
            [14, 15, 40, 41, 53, 54, 105, 106, 131, 132, 144, 145, 183, 184],
        ) : ((5, 3), [105, 106, 117, 184, 195])
    elseif source == "respiration.scresveg"
        return bog_or_fen ? ((4, 4), [105, 106, 183, 184]) :
               ((4, 2), [105, 106, 117, 184])
    elseif source == "pool_flux.humtrsvg"
        return bog_or_fen ?
               (
            (14, 6),
            [14, 15, 40, 41, 53, 54, 105, 106, 131, 132, 144, 145, 183, 184],
        ) : ((5, 3), [105, 106, 117, 184, 195])
    elseif source == "pool_flux.hetrsveg"
        return ((1, 1), [2])
    elseif source == "pool_flux.soilresp" && case_name == "feather_upland"
        return ((1, 2), [1])
    elseif source == "pool_flux.soilresp" && case_name == "no_moss_mineral"
        return ((1, 1), [1])
    elseif source == "respiration.socres_moss" && case_name == "feather_upland"
        return ((2, 1), [9, 15])
    end
    return nothing
end

function assert_branch_audits(transition, records, case_name, manifest)
    inventory = manifest["case_expectations"][case_name]
    active = Set(inventory["active_fields"])
    inactive = Set(inventory["zero_fields"])
    sources = Set(entry["source"] for entry in manifest["fields"])
    @test union(active, inactive) == sources
    @test isempty(intersect(active, inactive))
    for entry in manifest["fields"]
        source = entry["source"]
        shape = branch_audit_shape(entry)
        actual = branch_audit_value(transition, entry["julia"])
        expected = oracle_array(records, source, shape)
        @test size(actual) == shape
        if source in active
            @test any(!iszero, expected)
        else
            @test source in inactive
            @test all(iszero, expected)
        end
        contract = branch_ulp_contract(case_name, source)
        if isnothing(contract)
            @test actual == expected
        else
            (mismatch_count, maximum_ulps), indices = contract
            @test nonnegative_ulp_report(actual, expected) ==
                  (; mismatch_count, maximum_ulps)
            differences =
                abs.(
                    Int128.(float_bits(actual)) .-
                    Int128.(float_bits(expected))
                )
            @test findall(!iszero, differences) == indices
        end
    end
end

@testset "advance_stage_c matches pinned Fortran branch snapshots" begin
    manifest =
        TOML.parsefile(joinpath(BRANCH_ORACLE_DIRECTORY, "audit_manifest.toml"))
    for expected_case in (
        "dynamic_bog_sphagnum",
        "fen_sphagnum",
        "feather_upland",
        "no_moss_mineral",
    )
        case_name, records = branch_oracle_records(
            joinpath(BRANCH_ORACLE_DIRECTORY, "$expected_case.fixture"),
        )
        @test case_name == expected_case
        fixture = branch_oracle_fixture(records)
        transition = CLASSIC.advance_stage_c(
            fixture.state,
            fixture.parameters,
            fixture.forcing,
        )
        shared_shape = (1, 13, 20)
        layer_shape = (1, 20)
        @test transition.phases.shared.before_turbation.litrmass ==
              oracle_array(records, "before_turbation.litrmass", shared_shape)
        @test transition.phases.shared.before_turbation.soilcmas ==
              oracle_array(records, "before_turbation.soilcmas", shared_shape)
        @test transition.state.shared_pools.litrmass ==
              oracle_array(records, "final.litrmass", shared_shape)
        @test transition.state.shared_pools.soilcmas ==
              oracle_array(records, "final.soilcmas", shared_shape)
        @test transition.audit.shared.turbation_litter_delta ==
              oracle_array(records, "turbation_delta.litrmass", shared_shape)
        @test transition.audit.shared.turbation_soil_delta ==
              oracle_array(records, "turbation_delta.soilcmas", shared_shape)
        @test transition.state.peat_moss.moss_biomass ==
              oracle_array(records, "final.Cmossmas", (1,))
        @test transition.state.peat_moss.moss_litter ==
              oracle_array(records, "final.litrmsmoss", layer_shape)
        @test transition.state.peat_moss.peat_soil_carbon ==
              oracle_array(records, "final.peatSoilC", (1,))
        @test transition.state.peat_moss.upland_moss_soil_carbon ==
              oracle_array(records, "final.upMossSoilC", layer_shape)

        @test transition.phases.after_pool_update.peat_soil_carbon ==
              oracle_array(records, "after_pool.peatSoilC", (1,))
        @test transition.phases.after_moss_update_biomass ==
              oracle_array(records, "after_moss.Cmossmas", (1,))
        @test transition.phases.static_peat_reset_correction ==
              oracle_array(records, "final_reset.correction", (1,))
        @test transition.phases.final_geometry.peat_depth ==
              oracle_array(records, "final_geometry.peatdep", (1,))
        @test transition.phases.final_geometry.permeable_layer_thickness ==
              oracle_array(records, "final_geometry.delzw", layer_shape)
        @test transition.phases.final_geometry.soil_depth ==
              oracle_array(records, "final_geometry.soildpth", (1,))
        @test transition.state.geometry.peat_depth ==
              transition.phases.final_geometry.peat_depth
        @test transition.state.geometry.permeable_layer_thickness ==
              transition.phases.final_geometry.permeable_layer_thickness
        @test transition.state.geometry.soil_depth ==
              transition.phases.final_geometry.soil_depth
        assert_branch_audits(transition, records, case_name, manifest)

        if case_name == "dynamic_bog_sphagnum"
            @test fixture.parameters.static_peat_depth == 0
            @test all(iszero, transition.phases.static_peat_reset_correction)
            @test transition.state.peat_moss.peat_soil_carbon ==
                  transition.phases.after_pool_update.peat_soil_carbon
            @test transition.state.geometry.peat_depth !=
                  fixture.state.geometry.peat_depth
        end
    end
end
