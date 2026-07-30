export AbstractTemporalMode, LegacyDaily, ContinuousRate

"""
    AbstractTemporalMode

Compile-time strategy for how a model advances its state in time.

A temporal mode selects, at compile time, which discrete sequence a model
evaluates. It is a dispatch tag only: concrete subtypes are immutable
singletons carrying no data, so a model stores one as a type parameter or a
zero-size field.

Concrete subtypes:
- [`LegacyDaily`](@ref): apply a reference implementation's ordered map.
- [`ContinuousRate`](@ref): expose tendencies to ClimaLand's timestepper.

Models that support more than one mode implement their kernels as
`kernel(::AbstractTemporalMode, args...)` and let dispatch select the
formulation.
"""
abstract type AbstractTemporalMode end

"""
    LegacyDaily <: AbstractTemporalMode

Replicating mode: apply a reference implementation's discrete sequence, with
its step size, its operator ordering, and the points at which it applies
inputs. Exists so that parity claims against that reference are meaningful.

# Examples
```julia
using ClimaLand
mode = LegacyDaily()
```
"""
struct LegacyDaily <: AbstractTemporalMode end

"""
    ContinuousRate <: AbstractTemporalMode

Continuous-rate mode: expose tendencies to ClimaLand's timestepper rather
than replicating a reference's ordered map. Legitimately differs from the
reference at the integrator's order, so it carries its own acceptance
criterion.

# Examples
```julia
using ClimaLand
mode = ContinuousRate()
```
"""
struct ContinuousRate <: AbstractTemporalMode end

Base.broadcastable(mode::AbstractTemporalMode) = tuple(mode)
