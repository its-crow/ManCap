# ManCap

ManCap is a standalone VISE Luau mod for GTA VI roleplay. Version 0.5.0 replaces the controller menus with direct button chords and improves NPC targeting.

## Controller

Hold **LT** to put ManCap in control of the interaction. The game's Greet and Taunt context actions are disabled while LT is held.

| Chord | Action |
| --- | --- |
| LT + A | Grab arm; if already grabbed, let go |
| LT + X | Zip-cuff the aimed or nearest NPC |
| LT + Y | Low underhand throw |
| LT + B | High overhand throw |
| LT + D-pad Up | Driver seat |
| LT + D-pad Right | Front passenger seat |
| LT + D-pad Left | Rear left seat |
| LT + D-pad Down | Rear right seat |

Throwing uses GTA's ragdoll response with distinct low and high forward impulses. Face the NPC to target them; a close NPC can also be selected without aiming. The nearby-ped scan includes stationary and hostile peds, which the previous closest-ped query could miss.

## Keyboard controls

| Key | Action |
| --- | --- |
| J | Zip-cuff a nearby NPC |
| Z | Zip-cuff the currently detained NPC |
| U | Grab and escort |
| F | Place in front passenger seat |
| B | Place in a supported rear seat |
| K | Remove restraint; a seated NPC remains in the vehicle |

## Runtime and install

This is a VISE Luau script, not a native `.asi` plugin. Install the script as `scripts/mancap.luau` beside the VISE script directory used by your LMB 0.9.1 runner. The installer prompts for the exact `larp.exe` path.

## Source and build

The repository includes the readable script source, installer source, and [BUILDING.md](BUILDING.md) instructions. The installer embeds `payload/mancap.luau`; keep it synchronized with `mod/scripts/mancap.luau`.
