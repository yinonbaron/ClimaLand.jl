using Test
import TOML

if !isdefined(Main, :ClassicTrajectoryBundle)
    include(
        joinpath(@__DIR__, "..", "trajectory_bundle", "trajectory_bundle.jl"),
    )
end

const D1_INVENTORY_STAGE_C_SCHEMA =
    joinpath(@__DIR__, "..", "stage_c_trajectory_bundle", "schema.toml")
const D1_INVENTORY_SCHEMA = joinpath(@__DIR__, "schema.toml")

const D1_DERIVED_NAMES = (
    "audit.ammonium_nitrogen_budget_residual",
    "audit.nitrate_nitrogen_budget_residual",
    "audit.plant_nitrogen_budget_residual",
    "audit.organic_nitrogen_budget_residual",
    "audit.coupled_nitrogen_budget_residual",
)
const D1_DERIVED_DIMENSIONS = (
    ["tile", "pft_and_bare"],
    ["tile", "pft_and_bare"],
    ["tile", "pft"],
    ["tile", "pft_and_bare"],
    ["tile"],
)
const D1_DERIVED_SHAPES = ([1, 13], [1, 13], [1, 12], [1, 13], [1])
const D1_DERIVED_SCOPES = (
    "ammonium_nitrogen",
    "nitrate_nitrogen",
    "plant_nitrogen",
    "organic_nitrogen",
    "coverage-weighted coupled vascular and bare-ground nitrogen",
)
const D1_DERIVED_FORMULAS = (
    "abs(post_ammonium - (baseline_ammonium + fertilizer + deposition_nh4 - volatilization - nitrification - nitrification_no - nitrification_n2o + litter_mineralization + humus_mineralization - ammonium_immobilization - ammonium_uptake))",
    "abs(post_nitrate - (baseline_nitrate + deposition_no3 + nitrification - denitrification - leaching - nitrate_immobilization - nitrate_uptake))",
    "abs(post_green_brown_stem_root - (baseline_green_brown_stem_root + ammonium_uptake + nitrate_uptake + natural_bnf + anthropogenic_bnf - leaf_litterfall - stem_litterfall - root_litterfall))",
    "abs(post_litter_soil - (baseline_litter_soil + vascular_litterfall + free_living_bnf - litter_mineralization - humus_mineralization + ammonium_immobilization + nitrate_immobilization))",
    "abs(coverage_weighted_post_ammonium_nitrate_green_brown_stem_root_litter_soil - (coverage_weighted_baseline_ammonium_nitrate_green_brown_stem_root_litter_soil + coverage_weighted_total_bnf + coverage_weighted_fertilizer + coverage_weighted_deposition_nh4 + coverage_weighted_deposition_no3 - coverage_weighted_volatilization - coverage_weighted_leaching - coverage_weighted_nitrification_no - coverage_weighted_nitrification_n2o - coverage_weighted_denitrification))",
)

function expected_d1_derived(index)
    coupled = index == 5
    return Dict{String,Any}(
        "application_phase" => "derived_absolute_budget",
        "baseline" => "after_nitrogen_initialization",
        "budget_scope" => D1_DERIVED_SCOPES[index],
        "dimensions" => D1_DERIVED_DIMENSIONS[index],
        "dtype" => "float64",
        "evaluation" => "post_transition",
        "formula" => D1_DERIVED_FORMULAS[index],
        "fortran_name" => "derived",
        "independent_recomputation" => coupled,
        "moss_terms" => "excluded",
        "name" => D1_DERIVED_NAMES[index],
        "phase" => "audit",
        "residual_convention" => "absolute",
        "role" => "audit_diagnostic",
        "sampling" => "instantaneous",
        "section" => "audit_diagnostics",
        "shape" => D1_DERIVED_SHAPES[index],
        "source_phase" => "derived_absolute_budget",
        "units" => "g N m-2",
        "weighting" =>
            coupled ?
            "12 PFT fcancmx fractions plus bare fraction 1-sum(fcancmx); category 14 excluded" :
            "per source category; no coverage weighting",
    )
end

@testset "Stage D1 trajectory freezes exact derived records and sections" begin
    stage_c = TOML.parsefile(D1_INVENTORY_STAGE_C_SCHEMA)
    stage_d1 = ClassicTrajectoryBundle.load_bundle_schema(D1_INVENTORY_SCHEMA)
    fields = stage_d1["field"]

    @test fields[333] == Dict{String,Any}(
        "application_phase" => "outer_class_between_d1_calls",
        "dimensions" => ["tile", "pft_and_bare"],
        "dtype" => "float64",
        "formula" => "event 1: exact +0; event t>1: pre.nlitr_nitrogen[t] - post.nlitr_nitrogen[t-1]",
        "fortran_name" => "derived_intercall",
        "name" => "forcing.intercall_nlitr_nitrogen_delta",
        "phase" => "forcing",
        "recurrent_state_replacement" => false,
        "role" => "external_forcing",
        "sampling" => "beginning",
        "section" => "drivers",
        "shape" => [1, 13],
        "source_boundary" => "aggregate outer CLASS transfer between consecutive Stage D1 calls",
        "source_phase" => "derived_intercall_difference",
        "units" => "g N m-2",
    )
    @test fields[334:337] == stage_c["field"][102:105]
    @test fields[338:342] == [expected_d1_derived(index) for index in 1:5]
    @test Dict(
        section => count(field -> field["section"] == section, fields) for
        section in (
            "static_data",
            "initial_state",
            "drivers",
            "reference_state",
            "audit_diagnostics",
        )
    ) == Dict(
        "static_data" => 89,
        "initial_state" => 14,
        "drivers" => 74,
        "reference_state" => 71,
        "audit_diagnostics" => 94,
    )
end

