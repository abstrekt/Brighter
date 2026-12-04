# Changelog

## 1.0.0 — 2026-12-04

First public release.

- Brightness-up past 100% boosts an XDR display up to 2.0×; brightness-down removes the boost before macOS dims.
- Takes over the brightness keys entirely, so only one pop-up shows, styled like macOS's own brightness panel, with one combined normal-plus-boost bar and an estimated nits readout.
- Gamma-table method (default) and overlay method (`--method overlay`).
- Detects screens that can't go brighter and leaves the keys to macOS.
- Universal binary (Apple Silicon and Intel), macOS 13 or later. No menu bar icon; open the app again to quit.
