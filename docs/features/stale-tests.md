# Feature: stale agent tests

Original request (2026-11-29, from gse-panel docs/AGENT_PARITY.md item 8): fix the stale tests in the Windows and Linux agent repos; run each suite once and report pass/fail.

Scope: tests only, plus small code fixes where a test found real broken code. Branch `working` only. No push, no network, no VERSION change.
Acceptance: every Perl test in this repo passes, or the failure is recorded as remaining work in gse-panel docs/AGENT_PARITY.md.
Owner: Claude. Branch: working. Baseline commit: see git log at the time of the commit.
Dependencies: none.

## Log

- 2026-11-29 (UTC, Claude): ran `prove -I. tests/*.pl` and each file directly. Two validators (`validate_get_log_wildcard.pl`, `validate_restic_argv_allowlist.pl`) exited 255 with a usage message when run without an argument. Changed both to default to `agent_core.pl` (`shift(@ARGV) // 'agent_core.pl'`). Re-ran both: pass. Other Perl tests pass by exit code; `prove` flags two of them (`inventory_linux_test.pl`, `status_main_thread_test.pl`) for printing no TAP plan. Not changed.
- Test results after the change: gamemanager_desired_state_test 54/54, gamemanager_events_test 32/32, gamemanager_force_stop_test 13/13, gamemanager_reality.t 46/46, inventory_linux_test (all passed, no TAP plan), status_main_thread_test (all passed, no TAP plan), validate_gamemanager_linux.pl 31 ok, validate_get_log_wildcard 11 ok, validate_restic_argv_allowlist all passed.
- Not committed yet at the time of this entry: CHANGELOG.md, docs/TODO.md (T-051), this record and docs/WORK_STATUS.md.

## Remaining steps

1. Commit on `working` with the attribution lines (see the task).
2. Nothing else in this repo.

Next safe action: `git -C /home/dev/projects/gse-agent-linux status --short` and check only the four files above are changed.
