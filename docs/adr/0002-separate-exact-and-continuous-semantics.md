# Separate exact and continuous temporal semantics

Represent the source-pinned JULES update as an exact discrete map and develop the continuous-time formulation as a separate mode and task. This preserves operator-level Fortran parity without forcing JULES-specific update ordering onto the formulation intended for native ClimaLand integration.
