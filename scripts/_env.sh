# shellcheck shell=bash
# Sourced by the other scripts: loads .env (if present) without overriding variables that are already set.
load_env() {
	[ -f .env ] || return 0
	while IFS= read -r line || [ -n "$line" ]; do
		case "$line" in ''|'#'*) continue ;; esac
		key="${line%%=*}"; val="${line#*=}"
		case "$key" in *[!A-Za-z0-9_]*|'') continue ;; esac
		val="${val%\"}"; val="${val#\"}"; val="${val%\'}"; val="${val#\'}"
		[ -n "${!key+x}" ] || export "$key=$val"
	done < .env
}
