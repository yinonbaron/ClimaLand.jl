# CLASSIC Stage C raw snapshots

`schema.toml` freezes the `stage_c_v1` raw capture contract. It retains the
66 Stage B source fields, reclassifies outer-CLASS boundary input `delzw` as
`initial.delzw`, and adds 15 fixed plus 20 chronological peat-and-moss fields
for exactly 101 raw fields. `post.delzw` records the Stage C result, but CLASS
does not scatter that value back before the next daily gather.

The schema is site-neutral. Each capture receipt binds the concrete site,
chronology, source, executable, instrumentation, configuration, and input
hashes. Raw payloads remain external and non-redistributable.
