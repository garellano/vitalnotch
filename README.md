# VitalNotch

A tiny native macOS app that lives around the MacBook notch and shows how the laptop is doing:
CPU cores, memory, what Claude Code is up to, and how much of the weekly Claude limit is gone.

The one hard rule: a monitor must not become the thing that slows the machine down.

![The panels](docs/art/panels.png)

## What it shows

| Picture | Meaning | Click it to see |
| --- | --- | --- |
| Chip | One cell per core, brighter with load | Who keeps the cores busy, and the last 5 minutes |
| Memory module | Fills up and changes color with memory in use | Who holds the memory, and whether it spills to disk |
| Mascot | The most urgent thing among all Claude Code sessions | Every session, and the question that waits for you |
| Burst | Weekly Claude usage | Whether the week will last at this pace |

A click only explains. The buttons inside the panel act: answer a permission request, go to the
session, open the usage page or Activity Monitor. Nothing in the app can stop a process.

Click a session to follow it: its share of memory and cores stays lit and the rest goes dark.

The panel opens by itself for a new question from Claude, or when the CPU or memory stays critical
for 30 seconds. It never takes the keyboard when it does, and it leaves after a few seconds.

On a screen without a notch the same pictures sit in a small pill at the top center.

## Build and run

Needs macOS 14 and Xcode 16 or later.

```sh
scripts/build-app.sh
open dist/VitalNotch.app
```

Right-click the notch to quit.

## Connect Claude Code

The laptop part works on its own. For the mascot and the usage, Claude Code has to report events:

```sh
scripts/claude-integration.sh preview     # show the changes, change nothing
scripts/claude-integration.sh install     # back up, then add the hooks
scripts/claude-integration.sh uninstall   # remove exactly what install added
```

It adds its own hooks to `~/.claude/settings.json` and one line to a status line script, and leaves
the rest alone. Sessions that are already open may need a restart.

## Answering permission requests

Claude Code keeps asking in the terminal at the same time. The first answer wins.

- Only "Allow once" and "Deny". Nothing is ever allowed for later.
- "Allow once" appears only when the whole request fits in the panel. Hidden characters are spelled out.
- The buttons wake up after one second and do not react to Return.
- Requests from `claude -p` are left alone, since no one is there to answer them.
- If the app is closed or crashes, the terminal works as if it had never been there.

## Privacy

No network access and no telemetry. Events arrive through a Unix socket that only your user can
open. Commands stay in memory and are never logged. The only thing saved is the usage percentage.

## Cost

Measured on a 12-core M-series MacBook Pro: 0.07% of one core and 15 MB while closed. Processes are
counted only while a panel is open, which takes 2 to 4 ms every 2 seconds.

```sh
dist/VitalNotch.app/Contents/MacOS/VitalNotch --bench    # cost of each step
dist/VitalNotch.app/Contents/MacOS/VitalNotch --census   # who uses the machine, as text
```

## Code

| Target | Job |
| --- | --- |
| `VitalCore` | Readings, session state and the words of each panel. No UI |
| `VitalArt` | Turns values into pictures. No windows, no timers |
| `VitalNotch` | Windows, timers and the event socket |
| `vitalnotch-hook` | Small C helper that Claude Code runs on each event |

`swift test` runs everything. `VitalNotch --render <folder>` saves every picture and panel as PNG.
