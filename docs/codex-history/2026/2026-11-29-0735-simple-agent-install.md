# Task
Make "Add server: automatic install over SSH (Linux)" simple enough for every customer, and remove the jump-host mode.

## User Request
"I dont know where all this jump server stuff comes from, remove that and forget it. We dont do that." The flow the owner expects: the server is installed, he has the IP and a user, the panel just installs the agent and its prerequisites from the normal page; SSH settings are locked down last, not during setup (a production server needs public SSH and probably root). Also: work on the `working` branch, no feature branch. Real failures hit on the production panel: a second confirm page that rejected an empty key box, "private SSH address only", and a job that would fail because the agent user `gameserver` already existed.

## Problem
The first version was built for one private-network pilot: two pages (scan host key, then confirm and give the credential), a private-address-only rule and a separate management address, an optional jump host, sudo only without a password, and an installer that refused a machine that already had an agent or the agent user.

## Root Cause
Pilot-specific restrictions were built into the page, the job and the installer, so a normal new server (public IP, root or a sudo user with a password, possibly an earlier test agent) could not use it.

## Repositories Inspected
gse-panel (working), gse-agent-linux (working).

## Files Read
modules/server/deploy_server.php, includes/agent_deploy_job.php, includes/ssh_deploy.php, scripts/agent_deploy_worker.php, tests/agent_deploy_test.php, sql/migrations/0005 and 0019, install/gse_panel.sql, docs/AGENT_AUTO_INSTALL.md, BRANCHING.md, gse-agent-linux-install.sh.

## Files Changed
Panel: modules/server/deploy_server.php (one form, one submit), includes/agent_deploy_job.php, includes/ssh_deploy.php, scripts/agent_deploy_worker.php, tests/agent_deploy_test.php, sql/migrations/0020_agent_deploy_drop_jump.sql, install/gse_panel.sql, docs/AGENT_AUTO_INSTALL.md, docs/features/automatic-agent-install.md, docs/TODO.md, docs/WORK_STATUS.md, CHANGELOG.md. Agent: gse-agent-linux-install.sh, CHANGELOG.md, docs/TODO.md.

## Architecture Decisions
- One form: name, IP or host name, SSH port, SSH user, password or private key, optional public game IP, panel address. No second page. The panel reads the host key on the first connection, pins it for the job and shows the fingerprint (job log and result page). Trade-off accepted by the owner: the first connection is trusted.
- Any address is accepted for SSH and for the agent (the management address defaults to the SSH address); the old refusal of a management address equal to the public game IP is removed.
- Privilege: root runs the installer directly; otherwise `sudo -n`, else `sudo -S` with the login password on stdin (never on a command line, never logged). The mode is decided once per job in `deploy_privilege_mode()` and kept in `$ctx['state']`.
- The panel always passes `--reinstall`. Installer: existing agent user gets the --password-file password; an existing agent's Config.pm is saved, its service is reused and it is re-pointed to the panel; the agent listens on 0.0.0.0.
- Jump host removed from code, tests and docs; migration 0020 drops its five columns with an information_schema guard (re-run safe, and safe on fresh installs). `ssh_deploy_clean_pasted_key()` removed (only the jump host used it).
- The install never changes sshd, the firewall or the SSH user. SSH lock-down is a separate, later, optional step and is not built yet.

## Validation Performed
`php -l` on every changed PHP file; `php tests/agent_deploy_test.php` passes, including new tests for: a public IP as SSH/agent/game address, the minimal request, root login (no sudo steps), sudo with the login password (stdin, not in the log), no sudo (fails before upload), installer command for root/password/nopasswd and `--reinstall`. `bash -n` on the installer. NOT run: a real install with the new form, a browser check of the page, migration 0020 against a real database, the installer's new branches on a real machine.

## Git Commits
See `git log` on working: "Simplify the automatic agent install" in gse-panel and gse-agent-linux.

## Remaining Work
First real install of game4 (VM131, 15.204.131.197) from the production panel after the panel and agent releases. Optional later: SSH lock-down button. Note: the Codex CLI on the dev server returned 401 Unauthorized to OpenAI during this task, so Leroy's Codex run failed at once; the changes were made directly by Claude through Leroy's shell on `working` (no feature branch).
