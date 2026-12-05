# Windows file lock fix, failure reasons and diagnose_home (1.14.0)

Owner: Claude. Branch: working. Baseline: 1.13.3. Status: implemented and tested (fixtures only), not deployed, not verified on a host.

## Original request
Part 1: Windows file lock blocks games from starting (proven on game3: deny (W) and (W,D) give exit code 5; deny (WD,AD,WEA,WA) starts). Part 2: read-only RPC `diagnose_home` on both agents.

## Done (2026-12-05, Claude)
- GameManager.pm (same file in both agents): `pre_start_check` hook, reason "FAILED: launcher exit code N (...)" via `launcher_exit_text`. Test: tests/gamemanager_start_failure_test.pl.
- GSE/Diagnose.pm (same file in both agents), GSE/LockList.pm (save_lock_list, load_lock_list; same file), diagnose_home registered in agent_core.pl, tests/diagnose_test.pl.
- VERSION and the version constant set to 1.14.0.
- Linux: GSE/DiagnoseLinux.pm (ss, lsattr, /proc/mounts, df, journalctl parsers; permission rows), lock list remembered in locklists/ by lock_additional_files_logic.

## NOT DONE: files were read-only for the working user (owner leroy, mode 640)
CHANGELOG.md and docs/TODO.md could not be edited. Paste the text below into them.

### CHANGELOG.md, add "## 1.14.0 (2026-12-05)" above the older Unreleased entries (leave "## Unreleased" empty) and add:
- **A failed start did not say why:** the reason was only "Failed to Start: max restarts reached". When the start script ends with an error code it is now "FAILED: launcher exit code N (...)" (5 access denied, 2 and 3 file not found, other codes the number). `GameManager.pm` is the same file in the Windows agent.
- **New read-only RPC `diagnose_home(home_id)`:** the panel could not see why a home does not start. The agent answers with status, logs and stale flags, the last 40 agent log lines of the home (passwords hidden), wrong owner, missing execute bit, write-protected files outside the lock list, noexec mounts, ports and owners, game processes, memory, disk, recent out-of-memory kills and findings with fix hints (`GSE/Diagnose.pm`, `GSE/DiagnoseLinux.pm`, `tests/diagnose_test.pl`).
- Windows lock fix: see the Windows changelog (no Linux change).

### docs/TODO.md rows (table columns: ID | Type | Status | Item | Owner | Date; IDs continue after T-062)
| T-063 | todo | done | Failure reason with launcher exit code (GameManager.pm, shared with Windows). | Claude | 2026-12-05 |
| T-064 | todo | done | Read-only RPC diagnose_home (GSE/Diagnose.pm shared, GSE/DiagnoseLinux.pm, tests/diagnose_test.pl). | Claude | 2026-12-05 |
| T-065 | need | open | Deploy to game3 and start server 52 from the panel; check the deny entries are healed (icacls shows (DENY)(W) only from the new explicit rights) and the game starts (Windows agent change; Linux parity of the failure reason and diagnose_home to be checked on game4). | | 2026-12-05 |
