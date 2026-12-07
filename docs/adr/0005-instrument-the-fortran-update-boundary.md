# Instrument the Fortran update boundary

Maintain a narrow opt-in JULES patch that records complete pre-update state, external inputs, internal stock-changing fluxes, modifiers, and post-update state at every soil-biogeochemistry call. Trust the trace only when the instrumented build reproduces the stock build's ordinary trajectories and restarts, because standard diagnostics alone do not expose an atomic or complete translation boundary.
