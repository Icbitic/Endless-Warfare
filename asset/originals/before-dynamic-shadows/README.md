# Original assets before dynamic shadows

These are byte-identical backups from commit
`3b0d99e77f4c2814ae04f1145a9b6437c6bc01a7`, saved before removing baked cast
shadows. Do not overwrite them. `manifest.json` records hashes, active paths and
the exact shadow colors. This directory is excluded from imports and exports.

See [the cleanup and restoration guide](../../../docs/ASSET_SHADOWS.md) and
`tools/remove_baked_shadows.gd`. To restore an original, copy its backup to the
active path listed in the manifest and reimport the project.
