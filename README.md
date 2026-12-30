# ManCap

ManCap is a standalone VISE Luau mod for GTA VI roleplay. The goal is to restrain NPCs, escort them, and place them in a chosen vehicle seat.

## First prototype

The first playable slice is deliberately narrow:

- Aim at a pedestrian and press **J** to restrain them.
- Press **U** to have the restrained pedestrian follow you.
- Press **K** to release the selected pedestrian.
- The script uses VISE's verified GTA VI native catalog and fails closed if it cannot resolve a valid NPC target.

Vehicle seating and zip-tie-specific visuals come after the basic target, restraint, follow, and release loop works in game.

## Runtime

This is a VISE Luau script, not a native \`.asi\` plugin. It targets the same VISE runtime used by the LeGuys project. Install the script as \`scripts/mancap.luau\` beside the runner's VISE script directory. Do not copy game files or VISE runtime files into this repository.

## Controls

| Key | Action |
| --- | --- |
| J | Restrain a nearby NPC |
| U | Grab and escort the restrained NPC at your side |
| K | Release the restrained NPC |

## Development notes

- Native calls run only from \`vise.on_tick\` and are wrapped in \`pcall\`.
- Entity handles are validated before use.
- The feature is for offline single-player roleplay modding.
