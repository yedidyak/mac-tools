# Slot Bar

![Slot Bar menu](../../gallery/slot-bar/menu.png)

A menu-bar view of a small queue that stops several people (or AI coding sessions) from running too many heavy jobs
on one Mac at once. The queue is the `slot` command, bundled inside the app at `Contents/Resources/slot`
(python3, standard library only). The app just displays and edits the queue.

## Why it exists

AI coding tools make it easy to run many sessions in parallel: one per project, branch or task. Each session works
fine alone, but they all share one machine, and they tend to start their heaviest work at the same moment.
A laptop that comfortably runs one `yarn install` or one full test suite can grind to a halt, swap heavily, or
start killing apps when four sessions do it together.

Slot Bar gives the Mac a fixed number of **heavy slots** (default 2). A session asks for a slot before a heavy job,
waits in line if none is free, and gives it back when done. Light work (reading code, editing, small commands) never
needs a slot.

Typical heavy jobs worth putting behind a slot:

- **Large test suites:** full `jest`, `pytest` or `go test ./...` runs, especially with many parallel workers.
- **Compilation and type-checking:** `tsc` on a big repo, Xcode or Gradle builds, Rust or C++ builds, bundling.
- **Dependency installs:** `yarn install`, `npm ci`, `pod install`, `pip install` of large environments.
- **Simulators and emulators:** iOS Simulator, Android emulator, browsers for end-to-end tests.
- **Heavy git hooks:** a pre-push hook that runs lint, types and tests (use `--excl` so only one runs at a time).
- **Containers and local services:** Docker builds, local databases, dev servers started for a test run.

What you get:

- **Fair queueing:** first come, first served, with priorities. Bump an urgent session to the front from the menu
  or with `slot prio`.
- **Self-cleaning:** a lease expires on its own, and a job whose process died frees its slot. A crashed session
  can't hold the line forever.
- **Safety gates:** new jobs are held while free disk is low or memory pressure stays high.
- **One glance:** the menu-bar letters show how many slots are in use, and a click shows which session holds each one
  and for what.
- **Adjustable:** add or remove slots as your Mac, or the day's workload, allows.

## Widget

One coloured letter per slot: **green** free, **red** in use, **orange** lease about to expire, **gray** granting paused,
**purple** slot being removed ("draining"). A yellow `+N` means N jobs are waiting.
Click for: per-slot holder, job, worktree and age; force release; the queue with Boost / Lower / Cancel per request;
Add slot / Remove slot; Pause granting; Launch at Login; Install command-line tool.

## Command line

```
slot acquire --session NAME --what "job" [--worktree PATH] [--pid PID] [--prio N] [--ttl MIN] [--excl KEY] [--wait]
slot run     --session NAME --what "job" -- COMMAND...       # acquire, run, always release
slot release NAME|ID        slot heartbeat NAME        slot status [--json]
slot add-slot | remove-slot | slots N                      # capacity 1-8, default 2
slot prio TARGET N [--req]  slot pause | resume
```

- `--excl KEY`: never run two jobs with the same key together (for example a shared git pre-push hook).
- Removing a busy slot never kills its job; it disappears when released.
- Gates: free disk >= 40 GiB (`SLOT_MIN_DISK_GIB`), memory pressure above normal for under 30 s (`SLOT_PRESSURE_GRACE_S`).
  `SLOT_NO_GATE=1` bypasses both for one command.
- State: `~/.slotd/state.json`, log: `~/.slotd/events.log`. There is no daemon: every command takes a lock, reaps dead or expired
  leases, then grants.

## For AI coding sessions

Put this in each session's instructions (for example `CLAUDE.md` or `AGENTS.md`):

> Before any heavy job (full test suite, type-check or build, dependency install, simulator or emulator, heavy git hook),
> get a slot: `slot acquire --session <name> --what "<job>" --wait`. Release it with `slot release <name>` when finished.
> Or wrap the command: `slot run --session <name> --what "<job>" -- <command>`, which always releases, even on failure.
> Light work does not need a slot.

Example: two sessions on different projects both want a full test run.

```
slot run --session shop-api --what "full jest" -- yarn jest
slot run --session mobile-app --what "xcodebuild test" -- xcodebuild test ...
```

If both slots are taken, a third session simply waits in the queue and starts as soon as one frees up.

The Install command-line tool menu item links `slot` to the copy inside the app, so keep the app in `/Applications`.
