if !isdefined(@__MODULE__, :TestbedHistoricalSiteComparison)
    include(joinpath(@__DIR__, "historical_site_comparison.jl"))
end
if !isdefined(@__MODULE__, :TestbedNativeCASACNReconstruction)
    include(joinpath(@__DIR__, "native_casa_cn_reconstruction.jl"))
end
if !isdefined(@__MODULE__, :TestbedSelectedMIMICSCWorkflow)
    include(joinpath(@__DIR__, "selected_mimics_c_workflow.jl"))
end
if !isdefined(@__MODULE__, :TestbedSelectedMIMICSCNWorkflow)
    include(joinpath(@__DIR__, "selected_mimics_cn_workflow.jl"))
end
if !isdefined(@__MODULE__, :TestbedHistoricalSiteCASA)
    include(joinpath(@__DIR__, "historical_site_casa.jl"))
end
if !isdefined(@__MODULE__, :TestbedHistoricalMIMICSSite)
    include(joinpath(@__DIR__, "historical_mimics_site.jl"))
end
if !isdefined(@__MODULE__, :TestbedHistoricalCORPSESite)
    include(joinpath(@__DIR__, "historical_corpse_site.jl"))
end

const HISTORICAL_SITE_MODELS =
    TestbedHistoricalSiteComparison.available_historical_site_models()
Set(HISTORICAL_SITE_MODELS) ==
Set(("CASA-C", "CASA-CN", "MIMICS-C", "MIMICS-CN", "CORPSE")) ||
    error(
        "historical site entry point did not register all five configurations",
    )
