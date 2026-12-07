using Test
using ClimaLand.Soil.Biogeochemistry

const CLASSIC = Biogeochemistry.CLASSIC

@testset "CLASSIC Stage D1 exposes one deep public advance seam" begin
    public_names = names(CLASSIC)
    @test :advance_stage_d1 in public_names
    @test :advance_stage_d1! in public_names

    required_private_names = (
        :CLASSICStageD1Cache,
        :_stage_d1_cache,
        :_advance_stage_d1_cached!,
        :_advance_stage_d1_replay_cached!,
    )
    @test all(name -> isdefined(CLASSIC, name), required_private_names)

    if all(name -> isdefined(CLASSIC, name), required_private_names) &&
       isdefined(CLASSIC, :advance_stage_d1) &&
       isdefined(CLASSIC, :advance_stage_d1!)
        for FT in (Float32, Float64)
            cache = CLASSIC._stage_d1_cache(FT)
            @test cache isa CLASSIC.CLASSICStageD1Cache{FT}
            @test cache.stage_c isa CLASSIC.CLASSICStageCCache{FT}
            @test length(cache.transitions) == 2
            @test cache.transitions[1] !== cache.transitions[2]
            @test cache.phase_o[1] !== cache.phase_o[2]
            @test cache.active_slot == Int32(1)
            @test !cache.ready
        end

        public_advance_methods = collect(methods(CLASSIC.advance_stage_d1))
        public_mutating_methods = collect(methods(CLASSIC.advance_stage_d1!))
        @test all(method -> method.nargs == 4, public_advance_methods)
        @test all(method -> method.nargs == 4, public_mutating_methods)
    end
end
