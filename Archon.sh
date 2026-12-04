#!/bin/bash

# ===========================================
# Archon
# Intractive backup menu and backup engine
# Vesion: 2.4.0
# ===========================================


# Fail if any pipeline command fails.
set -o pipefail



# ---------- Preconditions ----------

# Get the absolute path of the script's directory
SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"

# Get the script's filename without its directory
SELF="${BASH_SOURCE[0]##*/}"


CONFIG_DIR="$SCRIPT_DIR/Archon_Configs"
CONFIG_FILE="$CONFIG_DIR/Archon.conf"
LOG_DIR="$SCRIPT_DIR/Archon_Logs"


# Check the user bash version
if (( BASH_VERSION[0] < 4 )); then
	echo "[ERROR] Archon needs Bash 4 or newer." >$2
	exit 1

# Copy the Version from the top of the file
ARCHON_VERSION="$(grep -m1 '^# Version:' "${BASH_SOURCE[0]}" | sed 's/^# Version: *//')"
ARCHON_VERSION="${ARCHON_VERSION:-?}"




# Display available command-line options
usage() {
	cat <<EOF
Archon $ARCHON_VERSION - backup manager

Usage:
./$SELF			open the interactive menu
./$SELF --run		run a backup now with Archon_Configs/Archon.conf (no menu, for cron)
./$SELF --help		show this help
./$SELF --version	show the version
EOF
}



MODE="menu"
case "${1:-}" in
	"")										;;
	--run|run)	MODE="run"							;;
	-h|--help)	usage; exit 0 							;;
	-V|--version)	echo "Archon $ARCHON_VERSION"; exit 0				;;
	*)		echo "[ERROR] Unknown option: $1" >&2; usage >&2; exit 2 	;;
esac


