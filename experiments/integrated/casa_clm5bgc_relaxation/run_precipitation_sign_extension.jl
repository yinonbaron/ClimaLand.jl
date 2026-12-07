#!/usr/bin/env julia

import JSON
import SHA

const ROOT = "/gpfs01/home/yinonmb/git/ClimaLand.jl"
const INPUT = "/work/yinonmb/climaland-casa-clm5bgc/issue93_native_inputs_precipitation_v2_retry2"
const OUTPUT = "/work/yinonmb/climaland-casa-clm5bgc/issue93_precipitation_sign_extension"
const ACCEPTED_MATRIX_REPORT = "/work/yinonmb/climaland-casa-clm5bgc/issue93_precipitation_sign_matrix/precipitation_sign_matrix.json"
const FORCING_MANIFEST = joinpath(INPUT, "native_forcing_cycle_manifest.json")
const RESTART_BUNDLE =
    joinpath(INPUT, "initial_restart/native_restart_bundle.json")
const HELD_CONFIG =
    joinpath(INPUT, "relaxation_config.precipitation-sign-held.json")
const VALIDATOR_PATH =
    joinpath(@__DIR__, "validate_precipitation_sign_extension.py")
const MATRIX_VALIDATOR_PATH =
    joinpath(@__DIR__, "validate_precipitation_sign_matrix.py")
const RUNNER_PATH = joinpath(@__DIR__, "native_year_runner.jl")
const WORKFLOW_PATH = joinpath(@__DIR__, "workflow.py")
const SOLVER_PATH =
    joinpath(ROOT, "src/standalone/Soil/soil_heat_parameterizations.jl")

const DAYS = 34
const TIMESTEP_SECONDS = 112.5
const ENDPOINT_SECONDS = DAYS * 86400
const REQUESTED_STEPS = round(Int, ENDPOINT_SECONDS / TIMESTEP_SECONDS)
const PRODUCTION_TIMESTEP_SELECTED = false
const ANNUAL_RUN_ENABLED = false
const MULTISITE_RUN_ENABLED = false
const PRODUCTION_RUN_ENABLED = false

const EXPECTED_SHA256 = Dict(
    ACCEPTED_MATRIX_REPORT => "3ca3f7771654a222f33e5b5382a323ab7f5eb3a2a18c127bdd4ab25cd58de9fa",
    FORCING_MANIFEST => "d7f5c8bb753e45b60f0067fadb03722c645b7d5c343e7c1799b8dba42bc2b01a",
    RESTART_BUNDLE => "85cbeebecd757daf1aae4fa7b6a17013894a257ec4da3297326732712a75a651",
    HELD_CONFIG => "e5e15f4e21f76045ab510f270f1162ada8fe85340901f93a9174b99b2259dec1",
    MATRIX_VALIDATOR_PATH => "7f5546f7f5baeb2282b1626fe04e17765d920f866bbbc07e45e121a47b1df7d7",
    RUNNER_PATH => "9c09793369ace88a2f17536842943feb77a758ab1e3a63aef6a057036a0de56c",
    WORKFLOW_PATH => "73741973700e779a950fa576defb1fd248405c8bab38f24f5f84dff07ad8ec60",
    SOLVER_PATH => "c0c9cc91c29739d7b2031fae4e3fba5fc028240f767270d419bc2f6ee8abe03b",
)

sha256sum(path) =
    open(path) do io
        bytes2hex(SHA.sha256(io))
    end

function wrapper_source_paths(asymptotic_policy, accuracy_budget)
    isnothing(asymptotic_policy) &&
        error("asymptotic policy must be materialized before launch")
    isnothing(accuracy_budget) &&
        error("accuracy budget must be materialized before launch")
    isfile(asymptotic_policy) || error("asymptotic policy artifact is absent")
    isfile(accuracy_budget) || error("accuracy budget artifact is absent")
    return [
        abspath(asymptotic_policy),
        abspath(accuracy_budget),
        ACCEPTED_MATRIX_REPORT,
        FORCING_MANIFEST,
        RESTART_BUNDLE,
        HELD_CONFIG,
        VALIDATOR_PATH,
        MATRIX_VALIDATOR_PATH,
        RUNNER_PATH,
        WORKFLOW_PATH,
        SOLVER_PATH,
        @__FILE__,
    ]
end

function preflight()
    ispath(OUTPUT) && error("refusing to reuse 112.5 s extension output root")
    REQUESTED_STEPS == 26112 || error("112.5 s step coverage changed")
    isinteger(1800 / TIMESTEP_SECONDS) || error("forcing alignment changed")
    isinteger(86400 / TIMESTEP_SECONDS) || error("daily alignment changed")
    for (path, expected) in EXPECTED_SHA256
        sha256sum(path) == expected ||
            error("immutable extension input changed: $path")
    end
    matrix = JSON.parsefile(ACCEPTED_MATRIX_REPORT)
    matrix["accepted"] === true || error("source matrix is not accepted")
    matrix["production_timestep_selected"] === false ||
        error("source matrix selected a production timestep")
    matrix["integration_timestep_seconds"] == [900.0, 450.0, 225.0] ||
        error("source matrix timestep family changed")
    return nothing
end

function main()
    preflight()
    if get(ENV, "CLIMALAND_EXTENSION_PREFLIGHT_ONLY", "0") == "1"
        println("corrected-sign 112.5 s extension design preflight accepted")
        return nothing
    end
    error(
        "112.5 s extension launch is held until versioned asymptotic and accuracy artifacts are independently approved",
    )
end

abspath(PROGRAM_FILE) == (@__FILE__) && main()
