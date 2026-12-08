#!/bin/bash
# Gives the agent account exactly one root command, /usr/local/sbin/gse-root, and nothing else.
# Run as root by install.sh and gse-agent-linux-install.sh (also on every agent update):
#   bash root-helper/install-root-helper.sh AGENT_USER GAME_HOME_ROOT SERVICE_NAME
# GAME_HOME_ROOT is the folder that holds the game server folders (<root>/<server id>);
# SERVICE_NAME is the agent's systemd service (agent_core, or gse-agent-<id>).
set -euo pipefail
agent_user="$1"
home_root="$2"
service_name="$3"
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

[ "$(id -u)" -eq 0 ] || { echo "install-root-helper.sh must run as root" >&2; exit 1; }
id "$agent_user" >/dev/null 2>&1 || { echo "No user $agent_user" >&2; exit 1; }
[ "$(id -u "$agent_user")" -ne 0 ] || { echo "The agent must not run as root" >&2; exit 1; }
case "$home_root" in /*) ;; *) echo "GAME_HOME_ROOT must be an absolute path" >&2; exit 1 ;; esac
[[ "$service_name" =~ ^[A-Za-z0-9_.-]{1,64}$ ]] || { echo "Bad SERVICE_NAME" >&2; exit 1; }

install -o root -g root -m 0755 "$here/gse-root" /usr/local/sbin/gse-root
umask 077
printf '%s\n' '# Written by the GSE agent installer. Read by /usr/local/sbin/gse-root (root only).' \
	"agent_user=$agent_user" "home_root=$home_root" "agent_service=$service_name" > /etc/gse-root.conf
chmod 0600 /etc/gse-root.conf

sudoers=/etc/sudoers.d/gse-agent
printf '%s\n' '# Written by the GSE agent installer: the agent account may run only the GSE root helper.' \
	"$agent_user ALL=(root) NOPASSWD: /usr/local/sbin/gse-root" > "$sudoers.new"
chmod 0440 "$sudoers.new"
visudo -cf "$sudoers.new" >/dev/null
mv "$sudoers.new" "$sudoers"

# No other root: out of the sudo and admin groups, and no older rules for this account.
for group in sudo admin wheel; do
	if getent group "$group" | cut -d: -f4 | tr ',' '\n' | grep -qx "$agent_user"; then gpasswd -d "$agent_user" "$group" >/dev/null; fi
done
for f in /etc/sudoers.d/*; do
	[ "$f" = "$sudoers" ] && continue
	if [ -f "$f" ] && grep -qE "^[[:space:]]*$agent_user[[:space:]]" "$f"; then
		mv "$f" "/root/$(basename "$f").disabled-by-gse-$(date +%Y%m%d%H%M%S)"
	fi
done

# Game servers run in scopes of the agent account's systemd user manager; lingering keeps it running.
loginctl enable-linger "$agent_user"
echo "gse-root installed: $agent_user may run only /usr/local/sbin/gse-root as root."
