source = read(
    joinpath(@__DIR__, "stage_d1_tolerance_contract_v3_tests.jl"),
    String,
)
fixed = replace(
    source,
    "include_string(Main, fixture_definitions, \"stage_d1_tolerance_contract_v2_fixture\")" =>
        "include_string(Main, fixture_definitions, joinpath(@__DIR__, \"stage_d1_tolerance_contract_v2_fixture\"))",
)
include_string(
    Main,
    fixed,
    joinpath(@__DIR__, "stage_d1_tolerance_contract_v3_tests_fixed.jl"),
)
