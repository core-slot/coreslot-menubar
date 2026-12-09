# coreslot-menubar

A macOS menu bar app for [coreslot](https://github.com/core-slot/coreslot).

coreslot has no daemon and no window of its own. This app watches one machine's coreslot from the
menu bar and shows:

- what runs now, how much memory each command uses, its peak and its reserve, and for how long it
  has run;
- what waits, in queue order, and why each one waits;
- where the machine's memory is: everything outside coreslot and what it is made of, Docker's VM,
  coreslot's commands and what they reserve beyond their use, the custom reserve kept free for
  you, and what is free for coreslot;
- whether the watchdog may stop a command, and which it would stop first;
- other machines, read over `ssh`;
- the last minutes to hours as a timeline.

The memory bar counts RAM. What coreslot manages is flat: each job in a colour of its own, what
the jobs reserve and free memory; what it does not, outside, Docker and the custom reserve, is
hatched in colours no job uses. Outside coreslot it shows the four largest apps, then Other, then
the RAM macOS's compressor occupies;
open, the outside block gives each app a bar of its memory in RAM and its compressed memory, the
figure Activity Monitor's Compressed Memory column shows. That figure includes what of it is in
swap, as macOS does not say per app what is in RAM and what is on disk; swap itself is a line
under the bar.

From the popover it can withdraw, reorder, start now, mark and stop jobs, set a running job's
reserve, switch the watchdog, and quit an app outside coreslot, each through coreslot's own
commands, and the same on another machine. Withdrawing, stopping and quitting always ask first.

Settings has one slider, **Keep free for you**: the share of this Mac's memory, 0–100 % and 0 by
default, that coreslot leaves to you, written with `coreslot memory <N>%`. Under it, what
everything outside coreslot uses now and how much that leaves. Raising it stops no running job;
new ones wait. The popover shows it as **Custom reserve**. A coreslot before 0.17 shows neither.

The app never writes into coreslot's state directory and opens no network connection of its own:
it runs the `coreslot` binary it found and, for other machines, `/usr/bin/ssh`. Every number it
shows is one coreslot reports, or is marked as a forecast, except what outside coreslot is made
of, which the app reads from this Mac's process table, and from `ps` on another machine.

## Other machines

Settings, Machines, lists `ssh` host names, none by default. While the popover is open each is read
at most every 30 s with `ssh -o BatchMode=yes -o ConnectTimeout=5 … <host> 'coreslot status
--json'`, and a click on its line shows that machine with the same actions. While a machine is
shown, what outside coreslot is made of there is read once a minute with
`ssh … <host> 'id -u; ps ax -o pid=,ppid=,uid=,rss=,comm='`: what each app has in RAM, as `ps`
gives no compressed or swapped memory. Each host needs:

- key login without a prompt: `BatchMode` never asks for a password or accepts an unknown host
  key, so log in once with `ssh <host>` in Terminal first;
- coreslot 0.14 or later on its `PATH`, or in `/opt/homebrew/bin` or `~/.local/bin` there; an
  older one is read, and says "update it" to an action it does not know.

## Requirements

- macOS 26 or later, on Apple silicon.
- coreslot 0.8.0 or later. With an older coreslot the app says so and shows what that release's
  `status --json` gives. Setting a running job's reserve and stopping a job need coreslot 0.14:
  an older one refuses them, and the app says "update it".

The app finds `coreslot` in `~/.local/bin`, `/opt/homebrew/bin`, `/usr/local/bin` and then on its
own `PATH`. In Settings it can be pointed at another binary, and, for development, at another state
directory, which it passes to coreslot as `CORESLOT_STATE_DIR`. Launch at login is a setting, off
by default, offered once the app runs from `/Applications`.

## Install

From the Homebrew tap, coreslot first and then the app, which is signed with a Developer ID and
notarised by Apple:

```sh
brew install core-slot/tap/coreslot
brew install --cask core-slot/tap/coreslot-menubar
```

The cask does not install coreslot, so an existing coreslot (for example in `~/.local/bin`) is the
one the app uses. To build from source, see [CONTRIBUTING.md](CONTRIBUTING.md).

## Verify the download

The release's sha256 is shown beside `coreslot-menubar-VERSION.zip` on its release page, and the
cask carries the same value, which Homebrew checks when it installs. For a zip downloaded by hand,
compare it with:

```sh
shasum -a 256 coreslot-menubar-VERSION.zip
```

Once the app is in `/Applications`, check that macOS accepts it as notarised:

```sh
spctl -a -vv /Applications/coreslot.app
```

It should say `accepted` and `source=Notarized Developer ID`.

## Uninstall

```sh
brew uninstall --cask coreslot-menubar
```

This quits the app and removes it. With `--zap` (`brew uninstall --zap --cask coreslot-menubar`)
its preferences and saved window state go too. If launch at login was on, its entry may stay in
System Settings → General → Login Items; remove it there. coreslot itself stays installed.

## Diagnostics

The app keeps its own log in the macOS unified log, which the system bounds and keeps; it writes
no file of its own. When the app showed or did something unexpected, read the last day with
`/usr/bin/log` (in zsh, macOS's default shell, a bare `log` is zsh's own builtin and fails):

```sh
/usr/bin/log show --predicate 'subsystem == "io.github.core-slot.menubar"' --last 1d --style compact
```

It logs changes, never every poll, in four categories:

- `status`: the coreslot found, changed or lost, with its path, and its version when found; each
  change in what `coreslot status --json` gave: a document, notices only, or a problem in the
  popover's words, which give the exit status or system error of a failed `status` (a state error,
  exit 3, gives none); and each notice as it appears and as it clears (degraded and its reason,
  format not understood, config error, an older coreslot, another schema).
- `actions`: each cancel asked, not asked (no coreslot, or another action in flight), declined,
  requested, refused (with what `status` then gave) or failed, with the ticket. Each stop asked, not
  asked, declined, not sent and why, or `SIGTERM` sent or failed with its errno, with a pid and a
  start time from one read: the check that ended the stop, or the read right before the signal (the
  pid that check or read was given, and `unknown` for the start time when the process could not be
  read), and the hold.
- `telemetry`: an error reading the telemetry or the run log, by stream (`samples`, `events`,
  `runs`) and errno, once while it lasts and once when it ends; choosing another coreslot or state
  directory starts afresh, so an error that outlasts the change is logged again.
- `settings`: the coreslot and the state directory chosen, by path, and launch at login turned on
  or off, with the status the system then reports and its error, if any.

Failures are logged as errors, everything else as notices. A process's arguments are never logged.
Text from the state directory, such as hold and ticket names (which carry part of a label) and
reasons, is logged with its control and invisible characters escaped, after the app's own facts, so
the system's cut of a long line takes the name, not the facts. For coreslot's own side, run
`coreslot doctor`.

## License

MIT, see [LICENSE](LICENSE).
