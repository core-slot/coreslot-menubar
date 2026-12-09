# Changelog

All notable changes to this project are recorded here. The format follows
[Keep a Changelog 1.1.0](https://keepachangelog.com/en/1.1.0/), and versions follow
[Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## Unreleased

### Changed

- One rule for hatching: what coreslot does not manage is hatched (outside, Docker and the custom
  reserve); coreslot's use, what its jobs reserve and free memory are flat. What the jobs reserve
  is a lighter indigo than their use, orange under a shortfall.
- Hatching is broad bands rising left to right, each half the part's height wide, in two close
  tones of the part's colour, where it was thin strokes: on the memory bar and its swatches,
  Docker's bar, the timeline and the popover's recent strip.
- Two parts side by side on the memory bar, Docker's bar, the timeline and the recent strip are
  parted by a clear 1 pt gap, cut from the wider of the two, so a part under 2 pt still shows.
- While the outside or the Docker block is closed, its part of the bar is one part in the colour
  of its legend item, outside's grey or Docker's blue-grey; open, it shows its apps or
  containers. Compressed memory's legend item shows while outside is open.
- The bar runs outside, Docker, coreslot's jobs, the custom reserve, then free memory, and the
  legend in the same order, one item each, its swatch first, in lower case: "coreslot used 9.2
  GiB", "coreslot reserved 3.0 GiB", "custom reserve 12.0 GiB", "free for coreslot 4.6 GiB". The
  line above the bar reads "free for coreslot" too.
- The reserve is the custom reserve: so named in the legend, under the pointer and in the line
  under the bar, with how to set it under the pointer. Past what is free, its item says both
  figures: "custom reserve 9.4 of 12.0 GiB". A coreslot older than 0.17 draws no reserve.
- Free memory's green is light in the dark appearance too, as is the custom reserve's hatched grey.

## v0.3.0 (2026-12-09)

### Added

- Keep free for you: a slider in Settings, 0–100 % of this Mac's memory, through
  `coreslot memory <N>%`, and Reserved for you in the popover (coreslot 0.17 or later; an older
  one shows neither).
- Under Reserved for you, while the reserve is above what is available: "Above the 9.4 GiB
  available, so nothing new starts."

### Changed

- The bar's legend no longer lists the reserve; its part of the bar names it under the pointer,
  as "Reserved for you 12.0 GiB" (with an older coreslot, as the legend did).
- The jobs' shortfall warning reads "Jobs hold 2.1 GiB more than is free".

## v0.2.3 (2026-12-02)

### Changed

- Apple's system colours only, split in two. The jobs have blue, purple, pink and yellow, solid,
  and nothing else in the app uses them. Everything else on the bar is hatched with one hatching,
  strokes rising left to right: outside coreslot's four largest apps in cyan, mint, green and
  brown, Other in grey, Docker's four largest containers in the same colours and its VM in grey,
  compressed memory in a darker grey (lighter in the dark), and what coreslot and the jobs reserve
  beyond use as before. Compressed memory's falling strokes are gone. Free memory and the reserve stay plain.
- The timeline's "Why they wait" strip is hatched as all waiting is, and its reasons, the waiting
  chips and the badges take colours no job has: cyan for waiting in line, red for memory
  pressure, brown for a restart, green for memory outside coreslot growing. The "stopped" badge
  is grey and "started now" cyan; the header's "tight" dot is orange.
- A job takes the next colour in turn that no running or waiting job shows, when it first
  appears and again when it starts anew to find its colour taken; its earlier runs on the
  timeline take the new colour. Up to four jobs at once never share one.
- Outside coreslot names its four largest apps, not five; the rest is Other. Docker's bar names
  its four largest containers; a fifth is drawn with the VM itself. Orange means memory is short
  or tight; no app, zone or job uses it.
- A closed block's parts on the bar are no longer faded: they are hatched as when it is open.

## v0.2.2 (2026-12-02)

### Fixed

- The popover no longer turns see-through while the pointer is on the memory bar. The label under
  the bar was drawn on a material, which made the menu bar window's glass clear; it is opaque now.

### Changed

- Compressed memory is hatched instead of dotted, on the bar, its legend item and the outside
  rows: grey strokes falling left to right, apart from coreslot's reserve, whose strokes rise in its
  own colour.

## v0.2.1 (2026-12-02)

### Added

- Another machine's detail has its own outside block: its apps, Other and your other processes,
  read with `ps` over `ssh` once a minute while that machine is shown; when `ps` cannot be read there, the
  block says so instead of showing an old list. `ps` gives what is in RAM
  only, so there is no compressed memory or compressor zone there, and nothing quits from here.
- Settings show this app's version, and the Homebrew command that updates it, if it was installed
  with Homebrew, with a Copy button.

### Changed

- The bar's outside part ends its five largest with Other, in a plum hue of its own: the apps past
  the five, your other processes when they are not among them, and system and other users. In the
  outside block, Other is one row with its size and bar; open, it lists its apps, with Quit, your
  other processes and system and other users. When the compressor could not be read, that last
  part holds the compressor's RAM too and is named "System, other users and the compressor".
- A bar part's name and size show under the bar as soon as the pointer is on it, and stay until it
  leaves; every part has one, the free and reserve parts their legend item's words.
- Free for new commands is light green and the reserve a darker grey, no longer two near-identical
  greys. Holding the mouse down on either legend item lights its part of the bar.
- The memory bar's compressor zone is dotted, darker than outside's plain rest, and has a legend
  item after outside's: "of it compressed 21.5 GiB, holding 48.6 GiB". A click on it opens the
  outside block, as outside's item does. When the jobs compress heavily and the compressor takes
  more RAM than the outside part, its zone is cut to that part, and the item, its hover and the
  outside block's line say so: "compressed 21.5 GiB, holding 48.6 GiB, not all of it outside".
- The swap line says what swap is: "Swap: 20.1 GiB on disk, compressed memory that did not fit in
  RAM".
- Each row of the outside block, and the person's other processes, has a two-tone bar: its memory
  in RAM in its zone's hue, then its compressed memory dotted, all rows on one scale. An app's
  compressed figure is now the one Activity Monitor's Compressed Memory column shows, read per
  process for the person's own processes, instead of its footprint less its RAM, which counted
  graphics memory as compressed. It includes what of it is in swap: macOS does not say per app
  what is in the compressor's RAM and what is on disk.

## v0.2.0 (2026-12-01)

### Added

- Machines: `ssh` hosts listed in Settings are read while the popover is open, each shown as a
  line with its level, a small memory bar and its counts, or why it could not be read. A click
  shows that machine's bar, jobs and watchdog, with the same actions over `ssh`, one at a time
  per machine, disabled while its reading is over a minute old. An action whose connection drops
  after it was sent says it may have happened and reads the machine again; it is never retried.
- Running rows show used, peak and reserved memory, badges and the time since the job started;
  the reserve can be set from the row (`coreslot trim --to`). Waiting rows show their reason as a
  chip and can be reordered by drag, started now, marked quiet or do-not-stop.
- The memory bar shows coreslot as one block, split by job on a click. Its outside and Docker
  parts are drawn in zones of what they are made of, each in a muted hue of its family: outside's
  around grey, Docker's around blue. Outside: the five largest apps or process groups by memory
  in RAM, then the RAM the compressor occupies, then a plain rest. Docker: the five largest
  containers, then the VM itself. The zones are faint while their block is closed and clear while
  it is open, and the rows of an open block carry the same colours. A zone's name and size show
  under the pointer. The watchdog line has a switch.
- The memory header says it counts RAM ("41.6 GiB of 48 GiB RAM in use"). Swap is on disk, never
  on the bar: while it is used, one line under the legend says "Swap on disk: 20.1 GiB (not
  counted in RAM above)".
- Outside coreslot, a block of its own, closed by default: one line with its size and, when the
  next job does not fit, how short it is ("Outside coreslot 39.3 GiB · 9.9 GiB short"). Open, it
  lists what outside is made of, against the next job's shortfall, with Quit for apps behind a
  confirmation. Each app shows its size as Activity Monitor does, and what of it is in RAM and
  what is compressed or in swap; what quitting would free is counted from what is in RAM, as "at
  least". The list is read off the main thread while the popover is open, every 5 s, and never
  while it is closed.
- A Docker block, closed by default: one line with what Docker Desktop's VM takes of the Mac, or
  Docker's state in words when there is no figure. Open, its bar shows what of that is
  containers, what is the VM itself (Linux's file cache and memory not yet given back to the
  Mac), and what the VM may still take; then the memory Docker estimates is free in it, and every
  container, the largest first.
  It is read from `coreslot status --json --docker` at most once in 30 s, only while the popover
  or the timeline is open, and needs no `docker` on the app's `PATH`. It says why when no Docker
  Desktop VM on the Apple hypervisor runs (Docker VMM, OrbStack and Colima are not read), when
  another engine runs, or when coreslot could not read Docker. A reading older than a minute is
  not drawn. The block is absent with Docker reading turned off and with a coreslot that does not
  know `--docker`, which is not asked again until its file changes.
- The outside and Docker blocks open and close from their line, from their part of the bar and
  from their legend item, all the same state, and slide open and closed (at once under Reduce
  Motion). Opened from the bar, a block scrolls into view. Both close with the popover.
- The popover is no taller than its screen: past that, everything between the header and the
  footer scrolls, and long lists scroll inside themselves.

### Changed

- The popover's memory says what is free for new commands beside the memory it is taken from,
  on a line of its own: "2.4 GiB free for new commands of 15.2 GiB available". The available
  memory is coreslot's headroom, what macOS can hand out now without paging, which is the
  machine's memory less the memory in use shown above it. coreslot's reserve and what its running
  commands may still grow into (set aside) come off it before anything is free for a new command,
  so a machine that looks half empty in a memory monitor can have nothing free for one. The
  legend names its free part "free for new commands" too.

### Fixed

- A command's result no longer waits for a process it left behind with its output open, such as
  an `ssh` connection master: it arrives once the command has exited and everything it wrote has
  been read.

## v0.1.1 (2026-11-13)

### Added

- The app's own log in the macOS unified log, subsystem `io.github.core-slot.menubar`: changes in
  what coreslot reports, the coreslot found, each cancel and stop and its outcome, errors reading
  the record, and the choices made in Settings. The README's Diagnostics section has the command
  that reads it.
- Stop and Withdraw without a pointer: a row that offers one also has it as its accessibility
  action and as an item in its context menu.
- `SECURITY.md`: how to report a vulnerability, and what the stop control checks and does not
  defend against.
- README sections on verifying the download and on uninstalling.

### Fixed

- Polling: a coreslot missing at one poll no longer leaves a second poller running for the life of
  the app, and a coreslot replaced or overwritten in place has its version read again.
- A coreslot whose version line lists several protocol formats no longer reads as not found.
- A request withdrawn in a terminal, or before the app was relaunched, shows "Cancel requested"
  as one withdrawn from the popover does: the app reads coreslot's pending cancels.
- The timeline says "past its usual time" and "no estimate" as the popover does, draws no start
  for an expected wait of 0, draws a run that went ahead when its wait timed out (`--on-timeout run`)
  as running from then, and leaves out pass-through runs.
- The release build no longer carries the debug map with the local build paths, and the release
  script refuses a build that carries a debug map, a local path or a debug hook (debug hooks were
  never in a release build).

## v0.1.0 (2026-11-13)

The first release: a menu bar view of one machine's coreslot, for macOS 26 or later on Apple silicon,
with coreslot 0.8.0 or later.

### Added

- The menu bar item, in one slot: a glyph that shows whether coreslot is idle, running, queueing,
  short of memory or unavailable.
- The popover:
  - running commands with their memory and expected finish;
  - waiting requests in queue order, with why each waits and when the first is expected to start;
  - the machine's memory split into coreslot's commands, their set-aside growth, everything outside
    coreslot, free memory and coreslot's reserve.
- Withdrawing a waiting request, and stopping a running command, each after a confirmation. The stop
  check is anchored in the process's own executable and start time, and the confirmation shows its
  real command line.
- A timeline window of the last minutes to hours: memory, runs and waits from coreslot's telemetry.
- Settings: the coreslot binary, a state directory for development, and launch at login.
- A signed, notarised and stapled build, installed as the `coreslot-menubar` cask from
  `core-slot/tap`.
