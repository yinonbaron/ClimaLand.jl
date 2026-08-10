using Test

include("run_stage_c_archive_consumer.jl")

@testset "Stage C strict campaign consumer CLI is fail closed" begin
    @test isdefined(Main, :stage_c_archive_consumer_main)
    documentation = string(
        Docs.meta(Main)[Docs.Binding(Main, :stage_c_archive_consumer_main)],
    )
    @test occursin("stage_c_archive_consumer_main(args)", documentation)
    @test occursin("consume_stage_c_campaign", documentation)
    @test occursin("PROGRAM_FILE", documentation)
    @test_throws ErrorException stage_c_archive_consumer_main(String[])
    @test_throws ErrorException stage_c_archive_consumer_main(["config.toml"])
end
