# CLASSIC Stage C trajectory bundle

`schema.toml` freezes the `stage_c_v1` replay contract. It contains all 101
raw Stage C fields plus four derived clamp and turbation conservation audits,
for exactly 105 fields. Derived fields are computed by the bundle generator
and are never presented as Fortran payloads.
