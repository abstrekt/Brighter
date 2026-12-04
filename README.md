<p align="center">
  <img src="docs/images/icon.png" width="128" alt="Brighter icon">
</p>

<h1 align="center">Brighter</h1>

<p align="center">
  <b>Make your MacBook Pro's XDR screen brighter than 100%, using the brightness keys you already use.</b><br>
  Free, open source and tiny, with no menu bar icon. A free alternative to paid "brightness upscaling".
</p>

<p align="center">
  <a href="https://github.com/abstrekt/brighter/releases/latest"><img src="https://img.shields.io/github/v/release/abstrekt/brighter" alt="Latest release"></a>
  <img src="https://img.shields.io/badge/macOS-13%2B-blue" alt="macOS 13+">
  <img src="https://img.shields.io/badge/Apple%20Silicon%20%2B%20Intel-universal-lightgrey" alt="Universal">
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-green" alt="MIT License"></a>
</p>

<p align="center">
  <img src="docs/images/popup.png" width="288" alt="Brighter's pop-up while boosting">
</p>

## What it does

MacBook Pros with a **Liquid Retina XDR** display can get much brighter for HDR video than macOS
allows for everyday content. Brighter unlocks that extra brightness for everything on screen.

There is nothing to click. Press **brightness up** as usual. Once macOS reaches 100%, keep pressing and
Brighter takes over:

| Screen brightness | You press | What happens |
|---|---|---|
| Below 100% | up / down | Normal macOS behaviour |
| 100% | up | Boost rises one step per press (1.1×, 1.2× … up to 2.0×). Hold to repeat. |
| Boosted | down | Boost drops back to off first, then macOS dims as usual |

Brighter handles every brightness key press itself, so you see one pop-up only: its own, in the same
place and style as macOS's brightness panel. The bar is one combined range (white for normal brightness,
yellow for the boost) and shows an estimate of the screen's brightness in nits.

| Level | Estimated brightness (14" M1 Pro) |
|---|---|
| 100%, no boost | ≈500 nits (Apple's spec for everyday content) |
| 1.5× | ≈750 nits |
| 2.0× (maximum) | ≈1000 nits (Apple's spec for sustained full-screen brightness) |

The nits are an estimate: macOS doesn't report them. Brighter scales macOS's linear brightness value,
calibrated so 100% matches Apple's 500-nit spec, and multiplies by the boost level.

## Which Macs

Brighter can only use extra brightness the panel physically has, and only XDR screens have it.

| Mac | Works? |
|---|---|
| 14" and 16" MacBook Pro with a Liquid Retina XDR display (2021 and later) | **Yes.** Tested on a 14" M1 Pro with macOS 27. Reports from other models welcome. |
| MacBook Air, 13" MacBook Pro, Intel MacBooks | **No.** These panels are already at their limit at 100%. Brighter detects this, shows "Not supported", and leaves your keys alone. |
| Desktop Macs with a Pro Display XDR or another HDR display | Not supported yet: the brightness keys control the built-in display. |

## Install

1. Download **Brighter-x.y.z.zip** from the [latest release](https://github.com/abstrekt/brighter/releases/latest) and unzip it.
2. Move **Brighter.app** to your **Applications** folder.
3. Open it. The app isn't notarized by Apple (that needs a paid developer account), so macOS blocks the
   first launch. Allow it once:
   - **macOS 15 and later:** System Settings › Privacy & Security › scroll down › **Open Anyway** next to "Brighter".
   - **macOS 13–14:** right-click Brighter.app › **Open** › **Open**.
   - Or in Terminal: `xattr -dr com.apple.quarantine /Applications/Brighter.app`
4. macOS asks to let Brighter use **Accessibility**. Click **Open System Settings** and turn on **Brighter**
   (System Settings › Privacy & Security › Accessibility). A "Brighter – Ready" pop-up confirms it works.
5. Optional, to start it at login: System Settings › General › Login Items › **+** › Brighter.

Prefer to build it yourself? See [Build from source](#build-from-source).

### Why Accessibility?

To continue past 100%, Brighter must catch the brightness key **before** macOS handles it, and stop
macOS from also handling it. That needs a keyboard event tap, which macOS only allows with the
Accessibility permission. Brighter acts only on the two brightness keys; every other key passes through
untouched. It has no network code and saves nothing to disk.

## Use

- **Boost:** set brightness to 100%, then keep pressing brightness up.
- **Back to normal:** press brightness down until the pop-up shows no boost.
- **Quit:** open Brighter again (it shows "Quit" and restores normal brightness), or run `pkill Brighter`.
- **Uninstall:** quit it, delete Brighter.app, and remove it from the Accessibility list.

**Heat and battery:** a boosted backlight uses more power, drains the battery faster and warms the Mac.

## How it works

1. **Switch on EDR.** A 1-pixel, click-through window with an EDR Metal layer
   (`wantsExtendedDynamicRangeContent`) asks for a colour brighter than white. macOS responds by putting
   the display into extended dynamic range (EDR) mode: the backlight goes up and normal content is drawn
   below the panel's maximum. The pixel sits in a corner, hidden by the screen's rounded edge.
2. **Use the headroom.** Brighter multiplies the display's gamma table
   (`CGSetDisplayTransferByTable`) by the boost level, so ordinary content fills the extra range.
3. **Stay within limits.** The level multiplies light, capped at 2.0× (500 → 1000 nits, the panel's
   sustained full-screen limit) and at the live headroom macOS reports
   (`NSScreen.maximumExtendedDynamicRangeColorComponentValue`). Turning the boost off or quitting
   restores the normal colour tables, and macOS restores them itself if the app crashes or is killed.
4. **Keys.** A Quartz event tap takes the system-defined brightness key events. Brighter sets system
   brightness itself in macOS's own steps (1/16, or 1/64 with Option-Shift) using
   `DisplayServicesGetBrightness` / `SetBrightness` from Apple's private DisplayServices framework,
   because there is no public API for it. Hence macOS never shows its own pop-up.

### Performance

Brighter does no per-frame work: it draws one pixel once, and the scaled gamma table is a lookup the
Mac's display hardware applies as it sends frames to the panel (that's how macOS gamma tables work,
though Apple doesn't document the internals). Measured on a
14" M1 Pro: 0.0% CPU and about 18 MB of memory while idle. The real cost is the brighter backlight
itself.

The `--method overlay` launch argument uses a full-screen multiply-blend overlay instead of the gamma
table, for comparison.

## Troubleshooting

| Problem | Fix |
|---|---|
| Nothing happens past 100% | Check Brighter is on in Privacy & Security › Accessibility. If it's on but still idle, remove it with **–** and add it again: each new version needs a fresh grant. |
| "Not supported" pop-up | Your screen has no extra brightness to unlock (see [Which Macs](#which-macs)). |
| Boost looks wrong or flickers | Another app that changes display colours (BetterDisplay, f.lux, Lunar, calibration tools) may be overriding the gamma table. Turn off its brightness features. |
| Nits look wrong for my Mac | They're an estimate calibrated on a 14" M1 Pro (500 nits at 100%). Newer models with brighter SDR modes will differ. |
| See what it's doing | `log show --last 5m --predicate 'subsystem == "io.github.abstrekt.brighter"' --info` |

## Build from source

Needs only the Xcode Command Line Tools (`xcode-select --install`).

```bash
git clone https://github.com/abstrekt/brighter.git
cd brighter
./build.sh
open Brighter.app
```

- `./build.sh --dev` signs the app by bundle ID, so the Accessibility grant survives rebuilds. Use it
  only on your own machine: any app signed with the same ID would match that grant.
- `./build.sh --release` also writes `dist/Brighter-<version>.zip` and its SHA-256 checksum.
- If your compiler is older than the newest installed SDK, `build.sh` falls back to the newest SDK that compiles.

| File | Role |
|---|---|
| `src/main.swift` | App lifecycle, key rules, timer, quit handling |
| `src/Booster.swift` | EDR window, gamma scaling, cap, restore |
| `src/KeyTap.swift` | Brightness key event tap |
| `src/Brightness.swift` | Reads system brightness |
| `src/HUD.swift` | The brightness pop-up |
| `tools/make-icon.swift` | Draws `assets/AppIcon.icns` |

## Contributing

The most useful thing right now is a report from your Mac model: does the boost work, and how does it
look? See [CONTRIBUTING.md](CONTRIBUTING.md).

## License

[MIT](LICENSE). Brighter is an independent project, not affiliated with Apple. It was written from
scratch using public Apple APIs and publicly documented techniques.
