# Security policy

## Reporting a vulnerability

Report it privately, through GitHub: on this repository's **Security** tab, choose **Report a
vulnerability** (GitHub's private vulnerability reporting). Please do not open a public issue for
it. Include the app's version (Get Info on `coreslot.app`), coreslot's (`coreslot version`), the
macOS version, and the smallest sequence of steps that shows the problem.

Only the latest release is supported. A problem in coreslot itself belongs to
[coreslot's security policy](https://github.com/core-slot/coreslot/blob/main/SECURITY.md), whose
threat model this app shares: cooperative admission control for one user on one host, with every
process of that user trusted.

## Scope

The app runs no program but the `coreslot` it found and, for the machines listed in Settings,
`/usr/bin/ssh`; it opens no network connection of its own and never writes into coreslot's state
directory. It finds `coreslot` in `~/.local/bin` first, with no
signature check: whoever can write there already decides what the user's shell runs.

Its actions are coreslot's own commands, run with their arguments as an array, and, here, stopping
a running command with a `SIGTERM` after a confirmation. On another machine each is one `ssh` call
whose remote string is built only from fixed words, ids that match coreslot's id grammar and sizes
the app formats; no label or other text from a status document reaches it. The host is the
person's setting and goes after `--`, so `ssh` never reads it as an option.

## The stop control

The adversary is a process that can write the state directory but may not signal other
processes, and forges a live hold. Before a `SIGTERM` the app reads `status` again and checks that:

- the hold is live and coreslot marks it stoppable;
- its pid names one process: from 2 up, never 0, -1 or a process group;
- the process at that pid runs the very `coreslot` file the app uses, by the device and inode of
  its mapped executable as the kernel reports them;
- the process started no later than its hold's admission plus 2 s. This guards against a pid
  reused under an honest hold, not against a forger, who writes that time (`start_ns`) itself;
- the person has seen the process's own command line, as the kernel reports it, and confirmed.

The checks run again after the confirmation, and nothing is sent unless they read the process that
was shown. Right before the signal the app reads that process's kernel facts once more (its
executable, start time and command line) and sends nothing if they changed; `status` is not read
again then.

What it does not defend: a writer of the state directory can still aim a stop at any process
running the same `coreslot` file, such as another `coreslot run`, one coreslot itself would not stop
included, or a `coreslot status --observe`. The confirmation then shows that process's real command
line, and the person decides.
