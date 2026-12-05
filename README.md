# System monitor (`yassine.sysmon`)

A bar widget for the [Omarchy](https://omarchy.org/) shell showing live CPU and
memory use, with a popup for per-core load, swap, and the busiest processes.

## Install

```bash
omarchy plugin add https://github.com/beav0team/omarchy-sysmon.git --enable
```

Pick the `right` section when asked. To install without enabling it yet:

```bash
omarchy plugin add https://github.com/beav0team/omarchy-sysmon.git
omarchy plugin enable yassine.sysmon --section right
```

The plugin only reads `/proc` and runs `ps`; it has no other dependencies.

## Requirements

- Omarchy 4.5 or newer (the Qt 6.12 shell with `PluginBarApi` and vertical bars).
- A Nerd Font for the CPU and memory glyphs, which Omarchy already provides.

## Remove

```bash
omarchy plugin remove yassine.sysmon
```

## Bar

| Interaction | Action |
|---|---|
| left click | open the popup |
| right click | toggle the percentage label (saved to `shell.json`) |
| middle click | open `btop` in a floating terminal |
| hover | tooltip with CPU, RAM, and 1-minute load |

The label shows the CPU percentage and, unless turned off, memory as well.
Readings turn the theme's urgent color at the warning threshold.

On a vertical bar (left or right edge), the 28 px width cannot hold the
horizontal icon-and-label row, so the glyph, CPU percentage, and memory
percentage stack on separate lines. The tooltip and popup are unchanged.

## Popup

- CPU percentage and memory in use.
- A track per resource, plus one per CPU core.
- Swap, when the machine has any.
- 1/5/15-minute load average.
- The five busiest processes by CPU.

`r` refreshes immediately, `b` opens `btop`, `Esc` closes, `Tab` moves to the
next bar panel.

## Settings

Editable from the Omarchy settings panel, or inline in
`~/.config/omarchy/shell.json`:

```json
{
  "id": "yassine.sysmon",
  "refreshIntervalSec": 2,
  "showLabel": true,
  "showRam": true,
  "warnThreshold": 90
}
```

`refreshIntervalSec` is clamped to 1–30 seconds. Only `/proc/stat`,
`/proc/meminfo`, and `/proc/loadavg` are read on the timer; `ps` runs at most
once every three seconds and only while the popup is open.

## IPC

```bash
omarchy-shell yassine.sysmon refresh
omarchy-shell yassine.sysmon toggle
omarchy-shell yassine.sysmon open
omarchy-shell yassine.sysmon close
```

## Development

```bash
node --test tests/                       # parsers
omarchy plugin validate .                # manifest schema
```

`Model.js` holds every parser and is pure JS, so the tests exercise the same
source the shell loads. `SysMonBar.qml` owns the poller; `SysMonPanel.qml`
reads its `snapshot` through `hostWidget`.

Editing a plugin file does not rebuild an already-mounted bar widget. Run
`omarchy restart shell` to load changed QML.

## License

MIT — see [LICENSE](LICENSE).
