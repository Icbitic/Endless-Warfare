# Documentation

| Topic | Manual |
| --- | --- |
| Runtime ownership and boundaries | [Architecture](ARCHITECTURE.md) |
| Local editor and services | [Editor workflow](EDITOR_WORKFLOW.md), [servers](SERVERS.md) |
| Durable state and storage | [Persistence](PERSISTENCE.md) |
| Island identity, geography and habitats | [Exploration goal](TERRAIN_GENERATION.md#island-identity-goal) · [Terrain](TERRAIN_GENERATION.md) |
| Current trees, meadow and wide views | [Foliage](FOLIAGE_RENDERING.md) |
| Linear lighting and authored keys | [Object lighting](OBJECT_LIGHTING.md) |
| Ground contact, casting and receiving | [Object shadows](OBJECT_SHADOWS.md), [asset shadows](ASSET_SHADOWS.md) |
| Shorelines, depths and reflections | [Water](WATER_RENDERING.md) |
| Clouds, rain and pixel haze | [Weather](WEATHER.md), [atmosphere](ATMOSPHERE.md) |
| Score, field recordings and controls | [Audio and credits](AUDIO.md) |
| Animation ownership | [Environment animation](ENVIRONMENT_ANIMATION.md) |
| Profiling and reproducible checks | [Performance](PERFORMANCE.md), [tests](../tests/README.md) |

These are current operating contracts. Dated experiment code and galleries have
been archived outside the project. The maintained world preview is launched with
`python3 tools/preview.py`; its output is generated under `builds/preview/`.
