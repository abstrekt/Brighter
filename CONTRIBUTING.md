# Contributing

Thanks for helping. Brighter is small on purpose: one job, done well, no settings screen.

## Reporting how it works on your Mac

Open an issue with the **Mac report** template, or include:

- Mac model and chip (Apple menu › About This Mac)
- macOS version
- What happened at 100% brightness when you pressed brightness up
- The log: `log show --last 5m --predicate 'subsystem == "io.github.abstrekt.brighter"' --info`

## Code

1. Build with `./build.sh --dev` (keeps your Accessibility grant across rebuilds).
2. Keep changes small and readable; plain AppKit, no dependencies.
3. Test the restore paths: turning the boost off, opening the app again to quit, and `pkill Brighter`
   must all return the screen to normal.
4. Write your own code. Don't paste code from other brightness apps; several have licenses that don't
   allow it.
