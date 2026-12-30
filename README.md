# ManCap

ManCap is a standalone VISE Luau mod for GTA VI roleplay. The goal is to restrain NPCs, escort them, and place them in a chosen vehicle seat.

## First prototype

The first playable slice is deliberately narrow:

- Aim at a pedestrian and press **J** to restrain them.
- Press **U** to grab and escort the restrained pedestrian at your side.
- Press **F** to place them in the front passenger seat of a nearby car.
- Press **B** to place them in an available rear seat.
- Press **K** to remove the restraint. If they are seated, they stay in the vehicle.
- The script uses VISE's GTA VI native catalog and checks the target and seat before acting.

## Runtime

This is a VISE Luau script, not a native \`.asi\` plugin. It targets the same VISE runtime used by the LeGuys project. Install the script as \`scripts/mancap.luau\` beside the runner's VISE script directory. Do not copy game files or VISE runtime files into this repository.

## Controls

| Key | Action |
| --- | --- |
| J | Restrain a nearby NPC |
| U | Grab and escort the restrained NPC at your side |
| F | Place them in a nearby car's front passenger seat |
| B | Place them in an available rear seat |
| K | Remove the restraint; a seated NPC stays in the vehicle |

## Development notes

- Native calls run only from \`vise.on_tick\` and are wrapped in \`pcall\`.
- Entity handles are validated before use.
- The feature is for offline single-player roleplay modding.
