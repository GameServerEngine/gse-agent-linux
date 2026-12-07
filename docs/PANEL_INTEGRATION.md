# GSE Linux Agent Panel Integration

Workspace reference: [`GSP-WORKSPACE.md`](../../GSP-WORKSPACE.md)

The Panel is authoritative. The Linux agent executes the work the Panel requests.

## Current Install And Config Defaults

New Linux installs default to:

- agent root: `/home/gameserver/GSP`
- run script: `agent_core_run`
- service: `agent_core.service`
- log file: `/home/gameserver/GSP/agent_core.log`
- update source: configured Git repository, branch, and source path in `Cfg/bash_prefs.cfg`

Legacy names such as `agent_core_run` remain wrappers or protocol compatibility details only.

The repository identity is `GSE/Agent-Linux`, but installed-agent compatibility names remain `agent_core`, `/home/gameserver/GSP`, `gsp_` config keys, `X-GSP-*` headers, `GSP_*` screen names, and `WORKSHOP_*` job markers until the Panel and field installs are migrated together.

## Legacy Workshop RPC

The dedicated Panel `steam_workshop` module still uses the legacy `steam_workshop` XML-RPC call.

Current compatibility rule:

- if the Panel sends a blank `config_file_path`, the Linux agent runs post-install logic only
- the generated script must skip all `cat` / regex / config-write logic in that case
- `WorkshopModsInfo` is still written so the Panel can list/uninstall installed items even when no game config file is edited
- new installs write per-home records under `WorkshopModsInfo/home_<home_id>/`
- each record stores mod string, Workshop item ID, title, installed folder/path, Workshop App ID, install status, and timestamps
- the generated job writes `<game_home>/WorkshopInstallStatus.json` as `running`, `completed`, or `failed`
- the generated job prints `WORKSHOP_INSTALL_COMPLETE` or `WORKSHOP_INSTALL_FAILED` so the Panel can avoid stale `Update in progress` displays if the generic update screen lingers

## Server Content Hook Runtime

The Linux agent prepares this runtime layout for generated content hooks:

- `_game_content/hooks/`
- `_game_content/generated/`
- `_game_content/runtime/`
- `_game_content/runtime/server_content.pids`

During stop/restart, hook watchdog PIDs are cleaned up before hook application PIDs. Main game server watchdog PIDs should not be written to `server_content.pids`.

Legacy `_alsoRun.pid` files remain compatibility input only. When present at the game home root or one level below it, the Linux agent imports those PIDs into the server-content cleanup path so stop, restart, force-stop, and start preflight clean legacy helper processes consistently with the Windows agent.

Start, Stop, Force Stop, Restart and status use `GameManager.pm` (shared with the Windows agent) with the Linux checks in `GameManagerLinux.pm`. The agent's 5 second check brings every server in line with its wanted state (RUNNING or STOPPED, in `<management_home>/status`): it launches, adopts a game that is already up, restarts a crashed game within the crash limit, and stops a game that is wanted STOPPED. `serverStart.sh` only runs the game (inside screen, as the server's user) and is rewritten before each launch. The optional bot is `<management_home>/_alsoRun.sh`; it runs only while the game is RUNNING. `startserver.sh` and `stopserver.sh` record RUNNING or STOPPED through `gse_ctl.pl`.

For lifecycle RPCs, `home_path` is the server-ID `management_home`. Linux validates the XML `game_key` with the same safe-directory rules as the Panel, derives `game_root=<management_home>/gamefiles` (as on Windows), and resolves Start executable/run-directory, game logs, environment substitutions, and pre-start command substitutions beneath `game_root`. It accepts either `gamefiles/...` or game-root-relative run directories, but rejects unsafe keys, absolute paths, traversal, and paths escaping management home. Install/update destinations already supplied as payload paths remain payload paths, while generated install control scripts stay in the agent temp directory.

## Agent Operations RPCs

The Linux agent exposes these structured RPCs for the Admin -> Servers per-agent interface:

- `agent_version` returns OS, agent code build version, and install path. The code build version is used even when legacy config files still contain an old `version` value.
- `agent_resource_snapshot` returns CPU, RAM, disk, load average, OS, code build version, and install path for Panel-side caching.
- `server_status` keeps Linux-native process/session/port checks and returns shared readiness fields used by the Panel on both agents, including port-validation settings, expected/listening/missing ports, `CPUUsage`, `MemoryUsage`, `ProcessRunning`, `StatusState`, `linux_pid`, and compatibility aliases.
- `force_stop_server(home_id, server_ip, server_port, home_path)` removes the matching startup flag, writes `status.stopped`, runs the shared hard-stop helper, verifies session/process/port absence, and returns a structured result. Protected or ambiguous port owners are reported as actionable failures instead of being killed. It never restarts the game server.
- `agent_self_update(payload)` records a pending restart-time update request.
- `agent_update_status` returns the latest `agent_core_update_state.json` content.

## Installer Lifecycle

`install.sh` supports `install`, `repair`, `reconfigure`, and `uninstall`. Install and repair fetch the configured canonical Git repository and branch, validate the staged payload, copy source-owned files, and preserve customer/runtime state. The staged and installed payload must include the Linux SteamCMD bootstrap at `steamcmd/steamcmd.sh`; missing bootstrap files are restored into an installed `steamcmd/` directory without overwriting existing SteamCMD runtime state. Reconfigure regenerates local config only. Uninstall removes the managed systemd service and known source-owned agent files while preserving customer data by default; `--purge-data` is the explicit destructive path.

The agent does not run SteamCMD during startup, and non-Steam operations do not require SteamCMD or internet access. Steam-specific installs, updates, version checks, and Workshop operations validate `steamcmd/steamcmd.sh` when invoked and fail with a Steam-specific error if the bootstrap is unavailable.

## Self-Update And Rollback

The running agent never replaces its own files. The Panel sends an `agent_self_update` request with `component`, `repo_url`, `branch`, and `source_path`; the Linux agent validates those fields, writes `agent_core_update_request.json`, and records `pending` in `agent_core_update_state.json`.

Restart-time updates are local wrapper behavior, not Panel business logic. On the next normal service or foreground restart, `agent_core_run` checks `agent_auto_update=1` in `Cfg/bash_prefs.cfg` and the pending request. It stages the requested Git repo/branch/source path, validates `agent_core.pl` with `perl -c`, validates `agent_core_run` with `bash -n` when present, creates one local restart-update backup, copies staged files into place, records the result, and then starts the agent.

The restart-time update config keys are:

- `agent_auto_update`
- `agent_update_repo_url`
- `agent_update_branch`
- `agent_update_source_path`

The shared update state contract uses `pending`, `running`, `completed`, `failed`, and `rolled_back`. Terminal failures remove the pending request so a failed request does not retry on every restart without a new Panel request.

The updater preserves host/customer data and local config:

- `Cfg/`
- `ServerFiles/`
- `Schedule/`
- `logs/`
- `screenlogs/`
- `steamcmd/`
- `startups/`
- `runtime_status/`
- `events/`
- `tmp/`
- `shared/`
- PID files

Restart-time updates use the same SteamCMD preservation rule as install and repair: restore missing bundled bootstrap files only, preserve existing `steamcmd/` state, and never delete `steamapps/` or downloaded Workshop/content data.

If the updated agent does not listen on its RPC port before the timeout, the updater stops the failed instance, restores the backup, starts the previous agent, and records `rolled_back` or `failed` in `agent_core_update_state.json`.

## Container Capability RPCs

The Linux agent has the same opt-in container boundary as the Windows agent
(`gse.container.v1`, shared module `GSE/Container/Runtime.pm`):

- `container_capabilities`
- `container_create`, `container_inspect`, `container_start`, `container_stop`,
  `container_restart`, `container_delete`

These are separate from the game-process RPCs. Existing Panel records keep
calling `universal_start`, `stop_server`, `restart_server` and `server_status`.
`container_capabilities` answers while the runtime is off, so the Panel can see
that support is installed. The other methods refuse until
`container_runtime_enabled => '1'` is set in `Cfg/Preferences.pm` (the default is
`'0'`). Only the Docker adapter exists. The Panel has no wrapper for these RPCs yet.

`agent_version` and `agent_resource_snapshot` also return `protocol_version` (1),
which the Panel's Update Agent action checks before it sends a release.

## Game servers in Docker (execution backend `docker`)

A GSE game server can run in a container instead of a screen session. It keeps its home,
`gamefiles` folder, FTP, file manager, ports and startup line. Native stays the default.

Agent setup (per node): run `scripts/gse_container_host.sh all` and
`scripts/gse_container_host.sh grant-agent <agent user>`, then in `Cfg/Preferences.pm` set
`container_runtime_enabled => '1'` and `container_allowed_images` (comma-separated image
prefixes, e.g. `eclipse-temurin:21-jre`). No image is allowed while the list is empty.

RPCs (all return JSON text in the `gse.container.v1` result shape; `result.game_state` on status):

| RPC | Arguments (before the encryption check value) |
|---|---|
| `container_game_start` | the 13 `universal_start` arguments, then `runtime_json` |
| `container_game_stop` | `home_id`, `runtime_json` (`stop_command`, `timeout_seconds`) |
| `container_game_status` | `home_id`, `runtime_json` (`readiness_port` = container port) |
| `container_game_command` | `home_id`, `runtime_json`, one console line |
| `container_game_logs` | `home_id`, `runtime_json`, line count |
| `container_game_remove` | `home_id`, `runtime_json` (stopped containers only; files stay) |

`runtime_json` = `{contract, target{server_id,home_id,allocation_id,owner_user_id}, payload{image{reference,digest,pull_policy}, resources{cpu_cores,memory_mb,memory_burst_mb?,pids_limit?}, ports{ip,assigned_blocks[],publish[]}, environment{}}, stop_command, timeout_seconds, readiness_port}`.

The agent, not the Panel, decides what is mounted: `<home>/gamefiles` (checked: real path,
no symlinks, owned by the server user, inside the home) at `/game`, and an agent-owned
control folder read-only at `/run/gse` (`launch.sh`, `console.in`). The container runs as
the server's Linux user with all capabilities dropped, no-new-privileges, a read-only root,
PID/CPU/RAM limits (no swap unless `memory_burst_mb` is set), bounded logs and the
`gse-games` network (no container-to-container traffic; the host firewall blocks the host
and private ranges). Restarts: the Panel sends `on-failure:3`, so Docker restarts crashes
only; a clean or panel stop stays stopped; the native watchdog is set to STOPPED for the
home; and the agent starts containers marked RUNNING again after an agent or host restart.
Disk quotas are not enforced (`storage_quota: false`). Native start returns `-18` while a
container for the home runs, and container start refuses while a native copy runs.

`game_state`: `CREATED`, `STARTING`, `ONLINE`, `STOPPED`, `FAILED`, `OOM`, `UNKNOWN`,
`RUNTIME_UNAVAILABLE`. A failed RPC never means stopped.

## Hardware inventory

`agent_hardware_inventory` returns a read-only description of the machine: CPU model and allowed CPUs, any cgroup CPU
quota, total and available memory, any cgroup memory limit, whether it is a virtual machine, the game volume and the
block devices. Unknown values are null, never 0. The code is `GSE/Resource/Inventory.pm` and the tests are
`tests/inventory_linux_test.pl`. The reply format, the schema and when the panel asks are in the panel repository:
`docs/agent-hardware-inventory-protocol.md`.

## Release updates (agent_update_helper.sh)

`agent_self_update` with a release `archive_url`, `checksum` and `version` downloads the archive, checks its SHA-256 and starts
`agent_update_helper.sh` in the background. The helper:

1. creates `agent_update_hold` and stops the agent. `agent_core_run` waits while that file exists, so nothing starts the
   agent again while files are replaced. The supervisor itself keeps running: under systemd it is the unit's main process,
   and ending it would end the unit and the helper with it. A hold older than 15 minutes is ignored;
2. re-checks the checksum, keeps one backup of the install, and copies the new files in (config and runtime data are kept);
3. releases the hold and starts the agent (`systemctl start`, or the screen-based start on older installs);
4. checks that the agent that is running started after the files were copied. A supervisor that predates the hold may have
   restarted the agent during the copy; that agent runs old code from memory, so the helper restarts it. It reports `ok` only
   when the running agent is new, and `failed` if it cannot get there;
5. restores the backup and restarts the previous agent if the new agent does not stay up.

The helper is run from the installed copy, so a fix to it protects updates made from the build that contains it. It also replaces itself
while it runs, so every step is in one function (`main`, called on the last line): bash reads a script as it goes, and without that a
helper that differs from the one it replaces reads from the wrong place and runs steps twice or stops half way.
`tests/validate_update_helper_race.sh` runs the helper against a fake agent (see the header of the script for how to run it).

## Status sample: per game server and container usage

`status_sample` (polled by the panel's status history poller) also returns one line per game
server in the homes index that has a status file, the same as the Windows agent:

    home.<id>=<state>|<cpu>|<ram>|<disk>|<disk_at>|<main_thread>

- `cpu`: percent of the whole machine over the one-second window the sample measures.
- `ram`: bytes of resident memory.
- CPU and RAM add up the game process and the bot with all their child processes (from the `pid`
  in `status` and `bot-status`), plus the server's own container `gse-h<id>-a<allocation>`.
- `main_thread`: the busiest single thread of those processes over the same window, in cores
  (`1.000` = one core fully busy). Most game servers do their work on one main thread, so this shows
  whether a slower core could keep up. A panel that reads only five fields ignores it.
- `usage.<id>=<json>` (version 2): raw telemetry for the same window, never percentages. Keys: `elapsed`
  (seconds), `cpu_seconds`, `thread_rate`, `read_bytes`, `write_bytes`, `read_ops`, `write_ops`,
  `backend` (`native` or `docker`), `io_kind`, `build`, `version`. The processes of the game, its bot and
  its container are counted once (union of PIDs). A process is identified by PID plus its start time, so a
  reused PID, a changed process tree or a counter that went backwards leaves that metric out (unknown).
  The panel (includes/resource_model.php) turns this into normalized demand using the host's calibration.
  Test: tests/status_main_thread_test.pl.
- `disk` and `disk_at`: size of the server folder and when it was measured. It is measured at most
  once a day per server and again after an install or update (a newer installation record or
  SteamCMD app manifest), one folder at a time on the machine, in a background child at idle CPU
  (nice 19) and idle disk priority (ioprio class idle), and not started while the 1-minute load is
  above the number of cores (cache in `resource-cache/<id>` of the agent folder); empty until then.

The sample also carries the server baseline once it has been measured:

    baseline={"measured_at":...,"cpu_model":"...","cores":8,"cpu_score":283222,"disk_write_mb_s":45.6,"fsync_ms_avg":27.45,"fsync_ms_p95":47.25,"volume":"/home/gameserver"}

It is measured once a day at a quiet moment (1-minute load under a quarter of the cores; after 30
hours under half) in a background child at idle CPU and disk priority: one thread hashing SHA-256
for one second (`cpu_score`, KB per second), 8 MB written and fsynced on the game volume
(`disk_write_mb_s`) and 32 fsynced 4 KB writes (`fsync_ms_avg`, `fsync_ms_p95`). The test file is
removed afterwards. `error` is set when the volume could not be written.

Docker containers that do not belong to a game server get their own lines, so workloads the panel
does not manage (such as a test server started by hand) are measured too:

    container.<n>=<name>|<image>|<cpu>|<ram>|<main process>

A process belongs to a container when its cgroup ends in `docker-<id>.scope` or `docker/<id>`.
Names and images come from `docker ps`; when the agent user cannot run docker, the name is the
short container id and the image is empty. The main process is the one using the most RAM.
