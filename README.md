# Aurora – Mod for Luanti

Green and violet curtains of light that drift across the northern sky on clear, cold nights.

## Installation
1. Copy the `aurora` folder into the `mods` folder of your Luanti installation
   (e.g. `~/.minetest/mods/` or `<Luanti>/mods/`).
2. Select a world → **Select Mods** → enable `aurora`.
3. Requires Luanti 5.9 or newer.

## How it works
- Each night, a random roll decides whether auroras appear (default: 60%). All players see the same night.
- Visible only under open sky and (by default) in cold biomes such as tundra, taiga, snow and ice.
- A single continuous curtain of light with a bright, sharp lower edge and a coloured fringe.
- Colours: every night has its own basic mood (mostly green, sometimes turquoise or yellow-green; fringe mostly violet, otherwise red, pink or blue). The hues shift slowly along the band and over the course of the night. With the *Colour variety* setting = 0 they stay constant.
- The curtain slowly billows and folds; it glows brighter at the folds, with fine rays flickering across it.
- During strong phases, a second, fainter band appears behind it.
- The curtain is anchored in the world: when you jump, climb or walk around nearby, it stays still in the sky. If you move far away (e.g. while flying), it glides after you without breaking up into separate pieces.
- The band of light appears in the north (+Z direction).

## Chat command
| Command | Effect |
|---|---|
| `/aurora` | show status |
| `/aurora on` | always show (also during the day and everywhere) – for testing |
| `/aurora off` | turn off |
| `/aurora auto` | normal mode |

Switching modes requires the `server` privilege. Tip for testing: `/aurora on` and `/time 0:00`.

## Settings
Under *Settings → All Settings → Mods → aurora*: probability, cold biomes only, temperature limit, density, distance, height, curtain height, brightness, colour variety, additive glow (off = recommended).

Tip: if the curtain looks pale, fog is often the cause – a higher view range (e.g. 200+) or a smaller distance helps.

## License
Code and textures: MIT

## Performance
The mod sends about 90 particles per second to each player. On servers with many players, the *Density* setting (e.g. 0.6) can reduce the network load.

## Credits
This mod was created with the help of Claude AI.
