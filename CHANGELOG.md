# Changelog

All notable changes to this project are recorded here. The format follows
[Keep a Changelog 1.1.0](https://keepachangelog.com/en/1.1.0/), and versions follow
[Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## Unreleased

### Added

- Machines: `ssh` hosts listed in Settings are read while the popover is open, each shown as a
  line with its level, a small memory bar and its counts, or why it could not be read. A click
  shows that machine's bar, jobs and watchdog, with the same actions over `ssh`, one at a time
  per machine, disabled while its reading is over a minute old. An action whose connection drops
  after it was sent says it may have happened and reads the machine again; it is never retried.
- Running rows show used, peak and reserved memory, badges and the time since the job started;
  the reserve can be set from the row (`coreslot trim --to`). Waiting rows show their reason as a
  chip and can be reordered by drag, started now, marked quiet or do-not-stop.
- The memory bar shows coreslot as one block, split by job on a click; outside coreslot opens what
  it is made of, with Quit for apps behind a confirmation. The watchdog line has a switch.

- A Docker section in the popover, below the lists: Docker Desktop's VM and the eight containers
  using the most memory, from `coreslot status --json --docker`. The app asks at most once in
  30 s and only while the popover or the timeline is open, and runs `coreslot` alone: it needs no
  `docker` on its `PATH`. The section says why when no Docker Desktop VM on the Apple hypervisor
  runs (Docker VMM, OrbStack and Colima are not read), when another engine runs, or when coreslot
  could not read Docker. A reading older than a minute, one from before the popover was last
  closed, is not drawn. The section is absent with Docker reading turned off and with a coreslot
  that does not know `--docker`, which is not asked again until its file changes.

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
