module TestbedHistoricalSiteComparison

const HISTORICAL_SITE_ADAPTERS = Dict{String, Any}()

canonical_model_name(model) = uppercase(strip(String(model)))

"""
    register_historical_site_adapter!(model, adapter)

Register `adapter(; cell_id, output_dir, workers)` under the canonicalized
`model` name. Adapters must return the structured result documented by
[`run_historical_site`](@ref).
"""
function register_historical_site_adapter!(model, adapter)
    name = canonical_model_name(model)
    isempty(name) && throw(ArgumentError("model name must not be empty"))
    HISTORICAL_SITE_ADAPTERS[name] = adapter
    return nothing
end

"Return the canonical model names registered at the historical-site seam."
available_historical_site_models() =
    sort!(collect(keys(HISTORICAL_SITE_ADAPTERS)))

"""
    run_historical_site(model; cell_id = 10997, output_dir, workers = 1)

Run one Representative-grid-cell model from its pinned post-spinup state over
the 1901--2014 historical period and compare it with the pinned Fortran oracle.
Adapters at this seam must not execute spinup stages or a Fortran process.

# Arguments

- `model`: One of the names returned by `available_historical_site_models()`.
- `cell_id`: Representative cell ID (defaults to 10997).
- `output_dir`: Destination for NetCDF output and the TOML comparison report.
- `workers`: Positive comparison-worker budget.

# Returns

The returned named tuple contains `model`, `cell_id`, `site`, `years`,
`initial_state_source`, `stages`, `output`, `report`, normalized `diagnostics`,
`comparison`, `passed`, and artifact/execution `provenance`. Its `stages` value
is always `(:historical,)` for the adapters supplied by this workflow.

# Examples

```julia
result = run_historical_site(
    "CASA-C";
    output_dir = "historical_site_comparison_output/casa-c",
)
@assert result.stages == (:historical,)
```
"""
function run_historical_site(
    model;
    cell_id::Integer = 10997,
    output_dir,
    workers::Integer = 1,
)
    workers > 0 || throw(ArgumentError("workers must be positive"))
    name = canonical_model_name(model)
    haskey(HISTORICAL_SITE_ADAPTERS, name) || throw(
        ArgumentError(
            "unsupported historical site model $name; available models: " *
            join(available_historical_site_models(), ", "),
        ),
    )
    return HISTORICAL_SITE_ADAPTERS[name](;
        cell_id = Int(cell_id),
        output_dir = abspath(output_dir),
        workers = Int(workers),
    )
end

end
