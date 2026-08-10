#!/usr/bin/env julia

const STAGE_C_CONSUMER_DIRECTORY = @__DIR__

if !isdefined(Main, :ClassicStageCRealSiteCapture)
    Base.include(
        Main,
        joinpath(STAGE_C_CONSUMER_DIRECTORY, "stage_c_real_capture.jl"),
    )
end
if !isdefined(Main, :ClassicStageCArchiveConsumer)
    Base.include(
        Main,
        joinpath(STAGE_C_CONSUMER_DIRECTORY, "stage_c_archive_consumer.jl"),
    )
end

"""
    stage_c_archive_consumer_main(args)

Parse `CAMPAIGN_CONFIG.toml EXTERNAL_RECEIPT.toml`, call
`consume_stage_c_campaign`, print the pass counts, and return its receipt. The
`PROGRAM_FILE` guard invokes this CLI adapter only when this file is executed
directly; including it for tests has no side effects.
"""
function stage_c_archive_consumer_main(args)
    length(args) == 2 || error(
        "usage: run_stage_c_archive_consumer.jl CAMPAIGN_CONFIG.toml EXTERNAL_RECEIPT.toml",
    )
    receipt = Main.ClassicStageCArchiveConsumer.consume_stage_c_campaign(
        args[1],
        args[2],
    )
    println(
        string(
            "sites=",
            receipt["site_count"],
            " passed=",
            receipt["passed_count"],
            " failed=",
            receipt["failed_count"],
        ),
    )
    receipt["status"] == "pass" || exit(1)
    return receipt
end

abspath(PROGRAM_FILE) == (@__FILE__) && stage_c_archive_consumer_main(ARGS)
