# ManCap

ManCap is a standalone VISE Luau mod for GTA VI roleplay. The current mod payload is v0.5.0. Installer / updater v0.6.0 adds installed-version display, file integrity checks, and a verbose process report.

## Controller (mod v0.5.0)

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

## Installer / updater v0.6.0

The installer shows its own version, the ManCap version embedded in its payload, and the installed ManCap version for the selected runner. Check setup, install, update, and uninstall actions write checkmarked or failed steps to the live report. The report can be copied or opened from the Tools row.

The installer verifies the installed script's SHA-256 and embedded version after installing or updating. It refuses to overwrite an installed script that has been edited since the installer recorded it.

## Keyboard controls

| Key | Action |
| --- | --- |
| J | Zip-cuff a nearby NPC |
| Z | Zip-cuff the currently detained NPC |
| U | Grab and escort |
| F | Place in front passenger seat |
| B | Place in a supported rear seat |
| K | Remove restraint; a seated NPC remains in the vehicle |

## Runtime and build

This is a VISE Luau script, not a native `.asi` plugin. Install the script as `scripts/mancap.luau` beside the VISE script directory used by your LMB 0.9.1 runner. The installer prompts for the exact `larp.exe` path.

See [BUILDING.md](BUILDING.md) for Windows installer build instructions. The installer embeds `payload/mancap.luau`; keep it synchronized with `mod/scripts/mancap.luau`.
