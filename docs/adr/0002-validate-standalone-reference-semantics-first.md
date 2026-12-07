# Validate standalone reference semantics before native coupling

The first Julia deliverable is a standalone JSBACH Soil Carbon model that reproduces the Reference Model's Discrete Reference Semantics in a One-Way Replay on CPU `Float64`. Validation advances from one process call through short trajectories to required Seasonal Reference Validation; native ClimaLand coupling, continuous reformulation, QUINCY, GPU execution, automatic differentiation, and `Float32` validation follow reference parity, keeping translation errors separate from integration and portability changes.
