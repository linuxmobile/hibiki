# Zig ↔ Rust parity check

Static and CLI parity review for the Phase 6 cutover. Runtime GUI parity still
needs a manual check on a Wayland session with a StatusNotifier host.

| Area                  | Rust                                                     | Zig                                                            | Status                                       |
| --------------------- | -------------------------------------------------------- | -------------------------------------------------------------- | -------------------------------------------- |
| `--help`, `--version` | Print and exit before GTK                                | Print and exit before app setup                                | Match; version follows `build.zig.zon`       |
| Default launch        | Show launcher on the primary instance                    | Show launcher on the primary instance                          | Match                                        |
| `--no-ui`             | Skip launcher, start in configured mode                  | Skip launcher, run keystroke overlays with no launcher         | Intentional divergence: Zig forces keystroke |
| `--daemon`            | Detach with `setsid`, no stdio                           | `fork` + `setsid`, stdio → `/dev/null`, re-exec with `--no-ui` | Match                                        |
| Control flags         | GApplication option forwarding                           | libdbus `dev.linuxmobile.Hibiki.Command` forwarding            | Match at CLI level; wire protocol differs    |
| Single instance       | `dev.linuxmobile.hibiki` GApplication name               | Same bus name, custom object path                              | Match                                        |
| Tray protocol         | ksni 0.2 (SNI + dbusmenu)                                | nanoui's SNI + `com.canonical.dbusmenu`                        | Match                                        |
| Tray menu             | Keystroke, Bubble, Sounds, Visual, Settings, Pause, Quit | Same labels/actions                                            | Match                                        |
| Tray tooltip          | `Hibiki Visualizer - Running/Paused`                     | Same                                                           | Match                                        |
| Tray icon             | SVG rendered in theme colors                             | Generated keyboard pixels in theme colors                      | Approximate; no SVG rasterization            |
| Pause indicator       | Rust never stores the paused flag                        | Zig stores it and updates tooltip/menu                         | Intentional fix                              |
| Sound/visual toggles  | ConfigService persists changes                           | `Repository.save` persists changes                             | Match                                        |
| Theme changes         | GTK setting + config watcher                             | Applied on `Done` and pause toggle                             | Smaller watcher surface                      |
| `--verbose`           | Enables info/debug logs                                  | Parsed, no logging subsystem yet                               | Known gap                                    |
| Unknown flags         | Rejected by GApplication                                 | Ignored                                                        | Known gap                                    |

## Verification performed

- `zig fmt --check build.zig zig/src/**/*.zig zig/src/*.zig`
- `zig build`
- `zig build test`
- `./zig-out/bin/hibiki --version`
- `./zig-out/bin/hibiki --help`
- `./zig-out/bin/hibiki` (launcher opens, GUI startup stays alive)
- `./zig-out/bin/hibiki --no-ui` with forwarded `--settings` and `--quit`

## Remaining cutover gate

Remove the Rust crate only after running both binaries side by side in a real
Wayland session and confirming the tray icon, menu clicks, compositor keybind
forwarding, and daemon startup behave as expected.
