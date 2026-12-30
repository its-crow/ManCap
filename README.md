# ManCap

ManCap is a standalone VISE Luau mod for GTA VI roleplay. Version 0.4.1 adds a controller-first NPC interaction flow.

## Controller

Press **LT** to open the context menu:

- **Grab**
  - **Zip cuffs** detains the aimed or nearest NPC and applies the game's handcuff state.
  - **Grab arm** detains and attaches the NPC at your side so you can walk them.
  - While grabbed, LT opens **Zip cuffs**, **Let go**, or **Put in car**. If you grab someone who is still seated, ManCap asks them to exit; choose Grab arm again once they are out.
  - **Put in car** opens door choices for the driver, front passenger, and rear seats. Unsupported seats and occupied seats are rejected.
- **Throw**
  - **Low throw (underhand)** gives a short, low forward toss.
  - **High throw (overhand)** gives a much taller, farther ragdoll launch.
  - Both use the game's ragdoll physics. The NPC is released from ManCap state after the throw so they can be targeted again.

## Keyboard controls

| Key | Action |
| --- | --- |
| J | Zip-cuff a nearby NPC |
| Z | Zip-cuff the currently detained NPC |
| U | Grab and escort |
| F | Place in front passenger seat |
| B | Place in a supported rear seat |
| K | Remove restraint; seated NPC remains in the vehicle |

## Runtime and install

This is a VISE Luau script, not a native `.asi` plugin. Install the script as `scripts/mancap.luau` beside the VISE script directory used by your LMB 0.9.1 runner. The installer prompts for the exact `larp.exe` path.

## Source and build

The repository includes the readable script source, installer source, and [BUILDING.md](BUILDING.md) instructions. The installer embeds `payload/mancap.luau`; keep it synchronized with `mod/scripts/mancap.luau`.
