# Runtime validation and performance

Measured on Apple M2, Godot 4.7.2, native Release build, generator 31, seed 12345. Two fresh processes ran after other validation finished. Timings are local observations, not production capacity estimates.

| Workload | Before | After (two runs) |
|---|---:|---:|
| Cold finished island | 82.3 ms | 13.7 / 13.8 ms |
| Streamed generation region | 1,669 ms | 1,288 / 1,294 ms |
| Whole archipelago partition | 17,009 ms | 3,279 / 3,229 ms |

Native masking, eight-neighbor smoothing and connected-land finishing remove repeated GDScript per-cell work. The archipelago field, finished island, decorated region and domain partition checksums all match the previous implementation. Shared generation admission also prevents terrain, domain and home services multiplying their worker allowances.

| Output | SHA-256 |
|---|---|
| Archipelago | `19af9c88a35b10a3ef237d3e4dde03b53e2c43b7da1862cbe8c855b511fd84a4` |
| Finished geometry | `7fbd5f91705ca820df665f7ec174b5df40cfadfa4f909fdf45c6f250598cfc61` |
| Decorated region | `7416775f8d563e027d0dec8132ee5ad80ef404e555cced7bcc73754952ef56e4` |
| Domain partition | `41afa9337df26b607b55b289a98b97d5ffab25e988b08311663729a0faff7fd0` |

Reproduce with `tools/benchmark_generation.gd`, optionally passing a seed and output path after `--`. Compare identical seeds, profiles and checksums in fresh processes without competing CPU workloads.

The persistence regression begins with 100,000 sparse edits and 2,000 entities. Its maximum native command reply is 131 bytes, independently of island state size; the former whole-state reply exceeded the 1 MiB transport limit. Tests also cover cursor/byte-bounded snapshots, worst-case JSON escaping, chunk-scoped reads, lost acknowledgements, SQL rollback, external version changes and graceful executor draining. AddressSanitizer, UndefinedBehaviorSanitizer and ThreadSanitizer passed this workload against temporary PostgreSQL instances with synchronous commits. This verifies exercised invariants, rather than a player-throughput claim.

Failure gates also terminate a dedicated database session, crash/restart the private PostgreSQL service through host lease expiry, and verify command retry/deduplication after recovery. Callback expiration rejects late and duplicate replies. Native overload checks run at least six waves over at least two seconds, filling a hot island's mailbox behind a row lock while another island and host heartbeats must still complete work; every admitted command must persist exactly once. Heartbeats renew one host lease instead of rewriting all its domains. These are correctness regressions, not a long-duration capacity benchmark.

`python3 tools/validate.py` covers resource/asset checks, randomized batches and region reservations, terrain/depth/vegetation, controls/rendering units, late replies, editor launch/supervision, incompatible-save resets and TLS multi-process transfer/recovery/reconnection and database outages. CI runs both the standalone native/PostgreSQL sanitizer matrix and the full headless Godot 4.7.2 validator. Rendered pixel checks remain available through the local validator's optional graphical mode.
