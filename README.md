# Invisibility Cloak (Resident Evil Requiem)

A REFramework Lua mod for Resident Evil Requiem that gives you an invisibility cloak with an energy bar.

Press the hotkey and enemies lose track of you completely. They stop chasing, stop searching and can't see, hear or feel you until the cloak ends. Attacking, running out of energy or pressing the hotkey again ends it. It never turns back on by itself.

## Features

- **Toggle cloak:** keyboard key (default `K`) or a controller combo (default `L3 + R3`), both rebindable in the menu.
- **Energy bar:** drains while cloaked (20 s by default) and refills slowly while uncloaked (60 s from empty by default). You can cloak at any charge above 0%.
- **Attacking breaks it:** shooting, melee or throwing ends the cloak. You turn it back on yourself. This can be switched off.
- **Truly unseen:** enemies drop their current chase, and sight, peripheral sight, flashlight, hearing, touch and alerts from other enemies are all ignored while you're cloaked.
- **Boss setting:** `Off` (bosses see you; the default), `Partial` (bosses can't see you but still hear and feel you) or `Full`.
- **Cloak effects:** black-grey screen tint with a vignette that pulses when energy runs low, and a flash when the cloak breaks. Your character model is not changed: RE9 body and clothing materials have no transparency setting.
- **HUD:** an energy bar you can move and resize, with the state shown (Active, Recharging, Ready, Empty).
- **Safe:** the pause menu and inventory pause the bar, while cutscenes, death and loading end the cloak. Every enemy setting the mod changes is put back when the cloak ends.

## Requirements

- [REFramework](https://github.com/praydog/REFramework-nightly/releases) (`dinput8.dll` next to `re9.exe`)

No extra plugins are required.

## Installation

1. Install REFramework by placing `dinput8.dll` into your Resident Evil Requiem game folder.
2. Extract the `reframework` folder from the release zip into your game folder (or install the zip with Fluffy Mod Manager).
3. Start the game. Press `Insert` and open REFramework -> Script Generated UI -> Invisibility Cloak to change settings.

## Settings

Saved to `reframework/data/invisibility_cloak.json`.

| Setting | Default | Notes |
|---|---|---|
| Keyboard toggle | `K` | "Change key", then press any key |
| Controller combo | L3 + R3 | Pick any buttons; all must be pressed together |
| Cloak duration | 20 s | How long a full bar lasts |
| Full recharge time | 60 s | Empty to full while uncloaked |
| Recharge delay | 0 s | Wait before refilling starts |
| Attacking ends the cloak | on | Shooting, melee, throwing |
| Bosses | Off | Off / Partial / Full |
| Hide from enemies that never lose you | off | Scripted chasers |
| Block enemy sensor checks | on | Enemies skip sight/hearing checks on you while cloaked |
| Screen overlay | on, 0.6 | Tint + vignette strength |
| Energy bar | on | Position and size adjustable |

## Uninstall

Delete these files and folders from the game folder:

- `reframework/autorun/invisibility_cloak.lua`
- `reframework/autorun/invisibility_cloak/`
- `reframework/data/invisibility_cloak.json` (settings)
- `reframework/data/invisibility_cloak.log` (log)

## Troubleshooting

- Something looks stuck after cloaking (an enemy that never notices you): untick "Enable Invisibility Cloak" in the menu. Every enemy goes back to normal at once. Reloading a save also clears it.
- The log in `reframework/data/invisibility_cloak.log` shows what the mod did. Please include it in bug reports.

## License

MIT, see [LICENSE](LICENSE).
