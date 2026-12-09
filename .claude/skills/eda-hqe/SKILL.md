---
name: eda-hqe
description: Run and manage EDA jobs on the eda-hqe job scheduler using its CLI (hqsub, hqstat, hqhost, hqlog, hqwait, hqdel, hqlogin). Use when GrouperSoC work needs to submit a batch EDA/simulation/PnR job to the scheduler, check queue or node status, follow job logs, wait on a job in a pipeline, cancel a job, or open an interactive/VNC session. This is the everyday job-operations skill; for GrouperSoC-specific SGE usage (NFS layout, PDK selection inside the container, LibreLane run dirs), use the sge-job skill instead.
---

<!--
Synced from git.home/TimothyNewman/homelab-sge .claude/skills/eda-hqe/SKILL.md.
The description and the "GrouperSoC notes" section are local; keep them on future syncs.
The upstream eda-hqe-jobs-debug skill it mentions is not copied into this repo.
-->

# eda-hqe — running jobs

eda-hqe is an SGE-style job scheduler that runs EDA workloads in isolated Docker
containers with CPU/RAM/GPU accounting. You interact with it through a handful of `hq*`
CLI tools. Treat `<cmd> --help` as the source of truth for the full flag list; this skill
covers the commands and the flags you'll actually reach for.

## Prerequisites

- The `hq*` CLIs must be installed and on `PATH`, and a daemon must be reachable.
- Auth is by API token. Provide it via the `EDA_HQE_TOKEN` env var, or write it to
  `~/.config/eda-hqe/token` (chmod 600). Without a valid token every call returns 401.
- If you don't have a token, ask the scheduler's admin for one — it's not self-serve.

## Submit a batch job — `hqsub`

```bash
hqsub --name <name> --cpus <n> --mem <8G> [options] <script.sh>
```

The positional argument is a shell script; it runs as `bash <script>` inside the container.
Common flags:

- `--name <name>` — human label shown in the queue.
- `--cpus <n>` — CPU cores to reserve.
- `--mem <8G|512M>` — memory; accepts `G`/`M` shorthand.
- `--gpu 0|1` — whether the job needs the GPU. It's a single on/off slot, **not** VRAM or
  fractional — request `1` if the job touches the GPU at all, `0` otherwise.
- `--priority <1-10>` — higher runs sooner among pending jobs.
- `--node <name>` — pin the job to a specific worker node (otherwise scheduler picks one).
- `--after <id,id>` — hold this job until the listed job IDs finish (dependencies).
- `--retry-on-exit <codes>` — **does not retry anything**, despite the name. It marks
  those exit codes as *success*, so the job lands in `DONE` instead of `FAILED`. Only pass
  it for a flow whose nonzero exit is genuinely benign; passing it speculatively to "make
  the job survive a flaky step" silently books real failures as passes, and `hqstat` will
  show `DONE` with a nonzero exit code. There is no retry mechanism in the scheduler.
- `--storage default|nfs|scratch` — where designs are staged. Use `scratch` for
  metadata-heavy flows (lots of small file opens) where shared-storage latency hurts.
- `--project <name>` — scope the job to `designs_dir/<user>/<project>` instead of the
  user's whole designs root. This matters even for the default live mount: a missing/wrong
  `--project` silently falls back to mounting the entire designs root, which is rarely what
  you want. **Always pass `--project`** unless the job genuinely needs the whole root.
- `--snapshot` — batch jobs mount the **live** designs directory by default (fast, no
  staging cost, but the job sees whatever's on disk when it starts, not a frozen copy).
  Pass `--snapshot` to instead stage an immutable, read-only copy before the job starts —
  reach for this if you'll be editing the same files while the job runs, or need an exact,
  reproducible record of what the job ran against. See the timeout note below: this is the
  slow path.
- `--snapshot-exclude <glob>` — only relevant with `--snapshot`; repeatable, skips extra
  paths from the snapshot on top of whatever the daemon already excludes (it can only add
  exclusions, not remove one the daemon config sets). No `/` matches a basename at any
  depth (e.g. `*.vcd`); a `/` in the pattern matches a source-relative path (e.g.
  `fpga-emul/vivado_proj/**`). Reach for this when a project has large generated/output
  content next to its inputs that isn't worth changing the daemon config for.

`hqsub` prints the assigned job ID. For interactive or GUI work, use `hqlogin` instead —
`hqsub` is batch-only.

### `--snapshot` submits can take a while to return

Without `--snapshot`, submit is fast — no hashing or copying happens. With `--snapshot`,
`hqsub` blocks until staging (hashing + copying) finishes, which can take a good while for
a real project even with `--project` scoping — 100–150 s isn't unusual for a multi-GB
design tree. The client timeout is 180 s specifically for this, so a plain hang on a
`--snapshot` submit usually means it's still staging, not stuck. If you ever do see a
timeout error (`Error: Request to http://<host>:4783/api/jobs timed out after ...s`), treat
it as a client-side timeout, not a submission failure — the job was very likely already
accepted and is staging server-side. Check `hqstat` before resubmitting; resubmitting on
sight of this error can queue a duplicate job.

## Check status — `hqstat` / `hqhost`

- `hqstat` — table of active and recent jobs (ID, name, state, resources), **your own jobs
  only** by default. Add `--all` to see every user's jobs (e.g. after the submit-timeout
  case above, when you need to find the job you just submitted by name). `hqstat --wide` adds
  peak RAM / CPU% columns; `hqstat --json [--all]` for machine-readable output when
  scripting a poll loop.
- `hqhost` — per-node resource summary (free vs. used CPU/RAM/GPU). Use this to see whether
  there's room before submitting, or `hqhost --json` for machine-readable output.

Job states: `STAGING → PENDING → RUNNING → DONE | FAILED | CANCELLED`. A cancel of a
running job goes through an intermediate `RUNNING → CANCELLING → CANCELLED` — the job keeps
its resource reservation until the container is confirmed dead, so don't assume `hqhost`
shows the freed capacity the instant you run `hqdel`.

## Follow logs — `hqlog`

```bash
hqlog <id> [--stream out|err] [--follow]
```

- `--stream err` — show stderr (default is stdout).
- `--follow` / `-f` — stream live as the job runs.

## Wait for a job — `hqwait`

```bash
hqwait <id>
```

Blocks until the job reaches a terminal state and **exits with the job's own exit code** —
so it composes in pipelines:

```bash
id=$(hqsub --name build --cpus 4 --mem 8G build.sh | awk '{print $NF}')
hqwait "$id" && ./next-step.sh
```

## Cancel — `hqdel`

```bash
hqdel <id> [id...] [--force]
```

Cancels queued or running jobs. Jobs already `DONE`/`FAILED`/`CANCELLED` can't be cancelled.
Without `--force`, `hqdel` prompts `Cancel job <id> (<name>, <state>)? [y/N]` and waits for
input — in a non-interactive context (script, no TTY) either pass `--force` or pipe an
answer, e.g. `echo y | hqdel <id>`.

## Interactive / GUI sessions — `hqlogin`

For an interactive shell, X11-forwarded tools, or a browser-based VNC desktop, use
`hqlogin` (not `hqsub`). It allocates the session and handles X11/VNC setup for you; see
`hqlogin --help` for the session flags.

## If a job won't start

Work through it in order:

1. `hqstat` — is it `PENDING` because of a `--after` dependency that hasn't finished yet?
2. `hqhost` — is there actually free CPU/RAM/GPU on the target node? A `--node`-pinned job
   waits until *that* node has room; an unpinned job waits until *some* node does.
3. `hqlog <id> --stream err` — read the container's error output for a real failure.
4. A `FAILED` state with a nonzero exit code usually means the job **script** failed — that's
   the script's bug, not the scheduler. Check the log before assuming an infrastructure issue.
5. A `--snapshot` job that dies mid-run complaining that a path under `/foss/designs` "does
   not exist" — when it clearly existed at submit — is not a flaky mount. See the
   snapshot-retention note in the `eda-hqe-jobs-debug` skill; ask a maintainer to check the
   daemon log for a `Pruned old snapshot` line matching the job's own `source_digest`.

## GrouperSoC notes

- Daemon: `export EDA_HQE_URL=http://nas.home:4783`.
- LibreLane full flow scales to ~20 cores. Grouper PnR and sim need no GPU.
- `Warning: --cpus N exceeds schedulable CPUs M` is advisory: `M` is the master node's
  capacity, not the pinned node's. Check `runnable` in `hqstat --json`.
- The `hqhost` table truncates node names and states; use `hqhost --json`.
- A job pinned to a node that goes `unreachable` stays `PENDING` with no error.
- A scheduler restart can orphan a job that `hqstat` still shows as `RUNNING`. If its log
  goes quiet, check CPU/RAM are still moving (`hqstat --wide`).
- Never submit `--snapshot` jobs concurrently under one `--project` from two worktrees.
- Logs and the submitted script are also in `/srv/eda/logs/<user>/job-<id>.{o,e,sh}`.
