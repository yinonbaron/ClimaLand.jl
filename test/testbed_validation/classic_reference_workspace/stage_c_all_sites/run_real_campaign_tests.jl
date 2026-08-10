module StageCRealCampaignTests

using Test

include("run_real_campaign.jl")

@testset "Stage C campaign CLI is isolated and fail closed" begin
    @test isdefined(Main.StageCRealCampaignTests, :stage_c_campaign_main)
    @test_throws ErrorException stage_c_campaign_main(String[])
    @test_throws ArgumentError stage_c_required_string(Dict(), "plan_path")
    @test Main.ClassicSiteExecution.stage_c_execution_contract().contract_version ==
          "stage_c_v1"
end

end
