<p align="center"><img src="docs/art/logo.png" width="112" alt="VitalNotch logo"></p>

<h1 align="center">VitalNotch</h1>

<p align="center">
See how your Mac is doing, and what <a href="https://claude.com/claude-code">Claude Code</a> is up to, right next to the notch.<br>
Four small pictures, always visible. One click tells you the story behind them.
</p>

<p align="center"><img src="docs/art/demo.gif" width="720" alt="The notch while Claude thinks, works and asks for permission, and the panel behind each picture"></p>

<p align="center"><sub>The pictures on this page are drawn by the app's own code, with made-up data.</sub></p>

> Early version. Unofficial side project, not affiliated with Anthropic.

## Why

Your Mac gets slow and you wonder who is to blame. Claude Code stops to ask for permission in a tab you are not
looking at. VitalNotch answers both at a glance, without another window to keep open.

It is also built to stay out of the way. With its panel closed it uses **0.07% of one core** while Claude rests, **0.16%**
while Claude works and the mascot moves, and about **20 MB of memory**.

## What you see

| Picture | | What it tells you |
| :---: | --- | --- |
| <img src="docs/art/picture-chip.png" width="66" alt="A chip with colored cells"> | **Processor** | One cell per CPU core. The harder a core works, the warmer its color |
| <img src="docs/art/picture-memory.png" width="66" alt="A memory module, almost full"> | **Memory** | Fills up with the memory in use and changes color as it runs out |
| <img src="docs/art/mood-working.gif" width="66" alt="The mascot at a laptop"> | **Claude sessions** | The most urgent thing among all your Claude Code sessions |
| <img src="docs/art/picture-burst.png" width="66" alt="A burst with most of its rays lit"> | **Claude usage** | How much of your weekly Claude limit is gone |

### The mascot

| <img src="docs/art/mood-sleeping.gif" width="66" alt="Asleep"> | <img src="docs/art/mood-thinking.gif" width="66" alt="Thought bubbles"> | <img src="docs/art/mood-working.gif" width="66" alt="Typing on a laptop"> | <img src="docs/art/mood-overloaded.gif" width="66" alt="Typing with a hard hat on"> | <img src="docs/art/mood-waiting.gif" width="66" alt="Raising a hand next to an exclamation mark"> | <img src="docs/art/mood-done.gif" width="66" alt="Celebrating next to a check mark"> |
| :---: | :---: | :---: | :---: | :---: | :---: |
| Nothing going on | Thinking | Working | 3 or more sessions busy | Needs you | Just finished |

### The colors

<img src="docs/art/levels.png" width="520" alt="Memory is mint under 60%, cream up to 80%, yellow up to 92% and red above. The weekly limit turns yellow at 75% and red at 90%">

Memory also turns yellow or red when macOS itself reports memory pressure.

## Click a picture

A click explains. The buttons inside the panel act.

| Sessions: answer Claude without looking for the tab | Processor: who keeps the cores busy |
| :---: | :---: |
| <img src="docs/art/panel-sessions.png" width="420" alt="A session asks to run a command, with the buttons Allow once, Deny and Go to session"> | <img src="docs/art/panel-cpu.png" width="420" alt="Tests keep 7 of 12 cores busy, with a chart of the last 5 minutes"> |
| **Memory: who filled it up** | **Usage: will your week last?** |
| <img src="docs/art/panel-memory.png" width="420" alt="27 of 32 GB in use, split by tests, Claude and apps"> | <img src="docs/art/panel-usage.png" width="420" alt="78% of the weekly limit used, running out Thursday night at this pace"> |

### Follow the cause

Click a session in the list to see how much of your Mac it uses, including the tests it started.

<img src="docs/art/panel-follow.png" width="420" alt="The session named shop uses 11 GB of memory and keeps 8 cores busy">

### It speaks up when it matters

The panel opens by itself when Claude asks for permission, or when the CPU or memory stays critical for 30 seconds.
It never takes your keyboard, and it leaves after 12 seconds if you ignore it.

### No notch? No problem

On a screen without a notch, the same pictures sit in a small pill at the top center.

<img src="docs/art/pill.png" width="720" alt="The four pictures in a black pill at the top of a screen without a notch">

## Install

1. **[Download VitalNotch](https://github.com/garellano/vitalnotch/releases/latest/download/VitalNotch.zip)** and open the zip.
2. Move **VitalNotch** to your Applications folder and open it.
3. Click the mascot, then **Connect**, to see your Claude Code sessions too.

**You need** macOS 14 or later, and Claude Code 2.1.335 or later for the sessions. The app is signed by Novigante S.C. and
checked by Apple, so macOS only asks once whether you want to open something from the internet. It is made for Apple silicon
and for Intel, but on Intel only the automated tests have run so far.

To start it with your Mac, add it in **System Settings → General → Login Items**.

### What "Connect" does

It backs up `~/.claude/settings.json`, adds its own hooks and leaves everything else as it was. Claude Code sessions that
are already open may need a restart. To see every change before you make it, run this in a terminal:

```sh
/Applications/VitalNotch.app/Contents/MacOS/VitalNotch --connect --preview
```

To undo it, right-click the notch and choose **Disconnect Claude Code**.

<details>
<summary><b>The burst stays empty?</b> It needs a status line</summary>

<br>

Claude Code shares your usage limits only with its status line, so VitalNotch listens there. It can add itself to a
status line script that has the line `input=$(cat)`. If you do not have one, this is enough:

```sh
cat > ~/.claude/statusline.sh <<'EOF'
#!/bin/bash
input=$(cat)
echo "$input" | plutil -extract model.display_name raw -
EOF
chmod +x ~/.claude/statusline.sh
```

Add it to `~/.claude/settings.json`:

```json
"statusLine": { "type": "command", "command": "~/.claude/statusline.sh" }
```

Then click the burst and choose **Look for it**. Claude Code reports these limits for Claude subscriptions, not for API
keys.

</details>

## Update

VitalNotch never connects to the internet, so it cannot tell you about a new version. To hear about them, choose
**Watch → Custom → Releases** on this page.

Quit VitalNotch, download it again and replace the one in Applications. Claude Code stays connected.

## Everyday use

| To do this | Do this |
| --- | --- |
| See the story behind a picture | Click it |
| Close the panel | Click outside, or press Esc |
| Answer a permission request | **Allow once** or **Deny** in the panel, or in the terminal as always |
| Go to a session | **Go to session**. It brings the app of that session to the front. In Ghostty it also looks for the exact tab, which is still experimental |
| See how much a session uses | Click it in the list |
| Connect or disconnect Claude Code | Right-click the notch |
| Quit | Right-click the notch → **Quit VitalNotch** |

The first time you use **Go to session**, macOS may ask whether VitalNotch can control your terminal.

## Is it safe to answer from the notch?

Claude Code keeps asking in the terminal at the same time, and the first answer wins. On top of that:

- **Only this once.** There is no "always allow", so nothing is approved for later.
- **The whole request is there,** and the folder where it would run. A long one scrolls, and the panel says how many lines
  it has. Read to the end before you allow it. If a part cannot be shown, "Allow once" is not offered.
- **No tricks.** Hidden characters are spelled out, and so are the usual lookalikes, such as a Cyrillic `о` in `docker`.
  Real line breaks are marked with `↵`, and a space at the edge of a line with `␣`. A link shows the file it leads to.
- **No accidents.** The buttons wake up after one second, and Return does nothing.
- **It fails safe.** If VitalNotch is closed or crashes, the terminal works as if it had never been there.

VitalNotch never stops a process on your Mac. It has no button for that.

## Privacy

- It never connects to the internet, and it has no telemetry.
- Claude Code talks to it through a local socket that only your user can open. It answers nobody else.
- Commands and prompts stay in memory. They are never saved or logged.
- The only things it saves are your usage percentage, when it resets, and that it already offered to connect.

## Uninstall

Right-click the notch and choose **Disconnect Claude Code**. Then quit VitalNotch and move it to the Trash. To remove the last traces, delete the folder
`~/Library/Application Support/VitalNotch` and run `defaults delete com.garellano.vitalnotch`.

The backups stay next to the files they copy, such as `~/.claude/settings.json`. Their names end in
`.vitalnotch-<date>.bak`. Delete them when you no longer need them.

## For developers

Native Swift and AppKit, with no dependencies.

| Target | Job |
| --- | --- |
| `VitalCore` | Readings, session state and the words of each panel. No UI |
| `VitalArt` | Turns values into pictures. No windows, no timers |
| `VitalNotch` | Windows, timers and the event socket |
| `vitalnotch-hook` | Small C helper that Claude Code runs on each event |

Build it yourself with Xcode 16 or later. This one is for your own Mac only, and macOS will ask again for the permission to
control your terminal:

```sh
git clone https://github.com/garellano/vitalnotch.git
cd vitalnotch
scripts/build-app.sh
rm -rf /Applications/VitalNotch.app
cp -R dist/VitalNotch.app /Applications/
open /Applications/VitalNotch.app
```

Quit VitalNotch before you replace it: macOS stops an app whose files change while it runs. `scripts/release.sh` makes the
signed download.

Found a security problem? Please [report it in private](SECURITY.md).

Run the tests with `swift test`. The app itself, `/Applications/VitalNotch.app/Contents/MacOS/VitalNotch`, has a few options:

| Option | What it does |
| --- | --- |
| `--connect`, `--disconnect` | The same as the button and the menu. `CLAUDE_CONFIG_DIR` picks another profile |
| `--connect --preview` | Prints what would change, and changes nothing |
| `--connection` | Tells what is connected |
| `--bench` | Measures the cost of each step |
| `--census` | Prints who uses the machine |
| `--showcase docs/art` | Draws the pictures of this page again |

The app stays light because it redraws a picture only when its value changes, reads the vitals every 2 seconds (5 on
battery), and counts processes only while a panel is open. The figures above were measured on an M2 Max.

## License

[MIT](LICENSE)
