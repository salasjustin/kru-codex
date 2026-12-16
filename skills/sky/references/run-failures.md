# When a run fails

`sky status` names the failure:
- `sandbox_restarted`: the sandbox rebooted, or its first process restarted, while the runner was up, usually from memory use. The error gives the restart time, the load and the last Bash command.
- `runner_killed`: the kernel killed the runner, or the sprite had less free memory than Sky's floor (`SPRITE_MIN_FREE_MB`).
- `runner_lost`: neither was seen.

Before `run.failed`, the run posts a `runner.warning` with free memory, uptime, top processes and any out-of-memory lines; read it first. After `sandbox_restarted` or `runner_killed`, change the step before rerunning it: commit first, bound the step's input, run test suites one at a time, and write the follow-up from `git status` on disk rather than the run's summary. Files in `/tmp` have been lost on a reboot, so keep anything needed in the worktree.

A sandbox can hold less memory than it reports, and every agent in an environment shares it, up to the environment's `concurrency`. Sky doesn't serialize heavy work, so run one heavy job (a full test suite, a build) per environment at a time.

Each run refreshes kru at start with a 30-second limit. A failed refresh logs one warning and the run keeps the cached kru, so a run can start on an older kru than the newest release.
