#!/bin/bash

# ===========================================
# Archon
# Intractive backup menu and backup engine
# Version: 2.4.0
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
if (( BASH_VERSINFO[0] < 4 )); then
	echo "[ERROR] Archon needs Bash 4 or newer." >$2
	exit 1
fi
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


# Parse command-Line arguments and determine the execution mode.(--help, --run)
MODE="menu"
case "${1:-}" in
	"")										;;
	--run|run)	MODE="run"							;;
	-h|--help)	usage; exit 0 							;;
	-V|--version)	echo "Archon $ARCHON_VERSION"; exit 0				;;
	*)		echo "[ERROR] Unknown option: $1" >&2; usage >&2; exit 2 	;;
esac

# Validate terminal for intractive menu
if [[ "$MODE" == "menu" ]]; then
	if [[ ! -t 0 || ! -t 1 ]]; then
		echo "[ERROR] The menu nees an interactive terminal (use --run for a headless backup)" >&2
		exit 1
	fi

	if [[ "${TERM:-dumb}" == "dumb" ]]; then
		echo "[ERROR] Unsupported terminal (TERM=${TERM:-unset})." >&2
		exit 1
	fi
fi


# Home directory of the real user (also when started with sudo)

if [[ $EUID -eq 0 && -n "${SUDO_USER:-}" ]]; then
	REAL_HOME="$(getent passwd "$SUDO_USER" | cut -d: -f6)"
else
	REAL_HOME="${HOME:-/}"
fi
[[ -d "$REAL_HOME" ]] || REAL_HOME="/"



# ---------- Colors and box Characters ----------
ESC=$'\e'
C_RESET="${ESC}[0m"

if [[ -z "${NO_COLOR:-}" ]]; then
	C_SCREEN="${ESC}[1;97;48;5;17m"  			# White on deep navy blue    
	C_BOX="${ESC}[0;30;47m"					# black on white
	C_TITLE_DEFAULT="${ESC}[1;34;47m"			# bold blue on white
	C_TITLE_ERR="${ESC}[1;31;47m"				# bold red on white
	C_TITLE_OK="${ESC}[1;32;47m"				# bold green on white
	C_SEL="${ESC}[1;97;48;5;17m"          			# bold white on deep navy blue (selected row)
	C_INPUT="${ESC}[1;30;46m"         			# bold black on cyan (input field)
	C_SHADOW="${ESC}[0;30;40m"        			# black (drop shadow)
else
	C_SCREEN=""
	C_BOX=""
	C_TITLE_DEFAULT=""
	C_TITLE_ERR=""
	C_TITLE_OK=""
	C_SEL=""
	C_INPUT=""
	C_SHADOW=""
fi

TITLE_COLOR="$C_TITLE_DEFAULT"


if [[ "${LC_ALL:-${LC_CTYPE:-${LANG:-}}}" =~ [Uu][Tt][Ff]-?8 ]]; then
	B_TL='╔'; B_TR='╗'; B_BL='╚'; B_BR='╝'; B_H='═'; B_V='║'; B_ML='╠'; B_MR='╣'; MARK='▶'
else
	B_TL='+'; B_TR='+'; B_BL='+'; B_BR='+'; B_H='-'; B_V='|'; B_ML='+'; B_MR='+'; MARK='>'
fi



# Colors for plain (non-menu) output used by --run
P_RED=$'\e[0;31m'
P_GREEN=$'\e[0;32m'
P_YELLOW=$'\e[0;33m'
P_BLUE=$'\e[0;34m'
P_RESET=$'\e[0m'




# ---------- Terminal handling ----------
IN_TUI=0
STTY_SAVED=""

term_enter() {
	STTY_SAVED="$(stty -g 2>/dev/null)"
	stty -echo 2>/dev/null
	printf '%s' "${ESC}[?1049h${ESC}[?25l"
	IN_TUI=1
}


term_leave() {
	printf '%s' "${C_RESET}${ESC}[?25h${ESC}[?1049l"
	if [[ -n "$STTY_SAVED" ]]; then
		stty "$STTY_SAVED" 2>/dev/null
	else
		stty echo 2>/dev/null
	fi
	IN_TUI=0
}

cleanup() {
	if (( IN_TUI )); then
		term_leave
	fi

	# Archon must not leave broken archive behind.
	if [[ -n "${BK_PARTIAL:-}" && -e  "$BK_PARTIAL" ]]; then
	       rm -f -- "$BK_PARTIAL"
	fi
}

trap cleanup EXIT
trap 'exit 130' INT TERM HUP

ROWS=24
COLS=80


# get the size of terminal
get_size() {
	local sz
	sz="$(stty size 2>/dev/null)"
	if [[ "$sz" =~ ^([0-9]+)\ ([0-9]+)$ ]]; then
		ROWS="${BASH_REMATCH[1]}"
		COLS="${BASH_REMATCH[2]}"
	fi
}


# Calculate the menu layout based on  the terminal dismensions.
BOX_W=72
TW=68

calc_layout() {
	get_size
	BOX_W=72
	if (( BOX_W > COLS -4 )); then
		BOX_W=$(( COLS - 4 ))
	fi
	TW=$(( BOX_W - 4 ))
}


# ---------- String helpers -------------
spaces() {
	local n="$1"
	(( n < 0 )) && n=0
	printf -v REPLY '%*s' "$n" ''
}

trunc() {
	REPLY="$1"
	local w="$2"
	(( w < 1 )) && w=1
	if (( ${#REPLY} > w )); then
		if (( w > 3 )); then
			REPLY="${REPLY:0:w-3}..."
		else
			REPLY="${REPLY:0:w}"
		fi
	fi
}

padr() {
	local s="$1" n=$(( $2 - ${#1} ))
	spaces "$n"
	REPLY="$s$REPLY"
}


# fit file path into the specified width
fit_path() {
	REPLY="$1"
	local w="$2"
	(( w < 1 )) && w=1
	if (( ${#REPLY} > w )); then
		if (( w > 3 )); then
			REPLY="...${REPLY: -$(( w - 3 ))}"
		else
			REPLY="${REPLY: -$w}"
		fi
	fi
}

# Safely quote a string for use in Bash commands.
shq() {
	if [[ "$1" == *[\"\$\`\\]* || "$1" == *$'\n'* ]]; then
		printf '%q' "$1"
	else
		printf '"%s"' "$1"
	fi
}

# Normalize a file path into an absolute canonical path.
normalize_path() {
	local p="$1"
	p="${p/#\~/$REAL_HOME}"
	
	[[ "$p" == /* ]] || p="$PWD/$p"
	realpath -m -- "$p"
}




# When started with sudo, hand new files back to the real user
fix_owner() {
	if [[ $EUID -eq 0 && -n "${SUDO_USER:-}" ]]; then
		chown "$SUDO_USER":"$(id -gn "$SUDO_USER")" "$@" 2>/dev/null || true
	fi
}





# ---------- Keyboard ----------

KEY=""
KEY_CHAR=""

# read_key [nav|text]  ->  sets KEY (and KEY_CHAR for typed characters)
read_key() {
	local mode="${1:-nav}" ch s1 s2 s3 rc
	KEY=""
	
	
	
	KEY_CHAR=""

	IFS= read -rsn1 -t 0.4 ch
	rc=$?
	
	
	
	if (( rc > 128 )); then KEY=TIMEOUT; return; fi
	if (( rc != 0 ));  then KEY=EOF;     return; fi

	
	case "$ch" in
		
		$'\e')
			if IFS= read -rsn1 -t 0.05 s1; then
				if [[ "$s1" == "[" || "$s1" == "O" ]]; then
					IFS= read -rsn1 -t 0.05 s2
					
					case "$s2" in
						A) KEY=UP ;;
						B) KEY=DOWN ;;
						C) KEY=RIGHT ;;
						D) KEY=LEFT ;;
						H) KEY=HOME ;;
						F) KEY=END ;;
						[0-9])
							IFS= read -rsn1 -t 0.05 s3
							case "$s2" in
								1|7) KEY=HOME ;;
								4|8) KEY=END ;;
								3)   KEY=DELETE ;;
								5)   KEY=PGUP ;;
								6)   KEY=PGDN ;;
								*)   KEY=OTHER ;;
							esac
							;;
						*) KEY=OTHER ;;
					esac
				else
					KEY=OTHER
				fi
			else
				KEY=ESC
			fi
			;;
		"")            KEY=ENTER ;;
		
		$'\x7f'|$'\b') KEY=BACKSPACE ;;
		$'\t')         KEY=TAB ;;
		$'\x15')       KEY=CLEAR ;;
		*)
			if [[ "$mode" == "text" ]]; then
				if [[ "$ch" =~ [[:cntrl:]] ]]; then
					KEY=OTHER
				else
					KEY=CHAR
					KEY_CHAR="$ch"
				fi
			else
				case "$ch" in
					q|Q) KEY=QUIT ;;
					j|J) KEY=DOWN ;;
					k|K) KEY=UP ;;
					.)   KEY=DOT ;;
					*)   KEY=OTHER ;;
				esac
			fi
			;;
	esac
}


# ---------- Menu engine ----------

MENU_TITLE=""
MENU_INFO=()
MENU_ITEMS=()
MENU_FOOTER=""
MENU_CHOICE=-1
MENU_KEY=""
ACT=()
SEL=0
TOP=0
VIS=1
INPUT_MODE=0
INPUT_BUF=""
INPUT_POS=0



draw_menu() {
	calc_layout

	local n=${#MENU_ITEMS[@]} ninfo=${#MENU_INFO[@]}
	local blank=0
	(( ninfo > 0 )) && blank=1
	local fixed=$(( 6 + ninfo + blank ))
	local maxv=$(( ROWS - 2 - fixed ))

	if (( BOX_W < 40 || maxv < 1 )); then
		printf '%s' "${C_SCREEN}${ESC}[2J${ESC}[1;1HTerminal too small - please enlarge the window.${C_RESET}"
		VIS=1
		return
	fi



	VIS=$n
	(( VIS > maxv )) && VIS=$maxv
	
	(( SEL < TOP )) && TOP=$SEL
	(( SEL >= TOP + VIS )) && TOP=$(( SEL - VIS + 1 ))
	
	(( TOP < 0 )) && TOP=0

	local H=$(( fixed + VIS ))
	local r0=$(( (ROWS - H) / 2 + 1 ))
	local c0=$(( (COLS - BOX_W) / 2 + 1 ))
	local r=$r0 i line text lp rp pos avail sp hl lsp rsp
	local out="${C_SCREEN}${ESC}[2J"

	printf -v hl '%*s' $(( BOX_W - 2 )) ''
	hl="${hl// /$B_H}"
	

	# drop shadow
	
	
	
	if [[ -n "$C_SHADOW" ]] && (( c0 + BOX_W + 1 <= COLS && r0 + H <= ROWS )); then
		for (( i = r0 + 1; i < r0 + H; i++ )); do
			out+="${ESC}[${i};$(( c0 + BOX_W ))H${C_SHADOW}  "
		done
		printf -v sp '%*s' "$BOX_W" ''
		out+="${ESC}[$(( r0 + H ));$(( c0 + 2 ))H${C_SHADOW}${sp}"
	fi

	# top border
	out+="${ESC}[${r};${c0}H${C_BOX}${B_TL}${hl}${B_TR}"
	(( r++ ))

	# title
	trunc "$MENU_TITLE" "$TW"
	text="$REPLY"
	lp=$(( (TW - ${#text}) / 2 ))
	rp=$(( TW - ${#text} - lp ))
	spaces "$lp"; lsp="$REPLY"
	spaces "$rp"; rsp="$REPLY"
	out+="${ESC}[${r};${c0}H${C_BOX}${B_V} ${lsp}${TITLE_COLOR}${text}${C_BOX}${rsp} ${B_V}"
	(( r++ ))

	# separator
	out+="${ESC}[${r};${c0}H${C_BOX}${B_ML}${hl}${B_MR}"
	(( r++ ))

	# info lines
	for line in "${MENU_INFO[@]}"; do
		trunc "$line" "$TW"
		padr "$REPLY" "$TW"
		out+="${ESC}[${r};${c0}H${C_BOX}${B_V} ${REPLY} ${B_V}"
		(( r++ ))
	done
	if (( blank )); then
		spaces "$TW"
		out+="${ESC}[${r};${c0}H${C_BOX}${B_V} ${REPLY} ${B_V}"
		(( r++ ))
	fi

	# items
	for (( i = TOP; i < TOP + VIS; i++ )); do
		if (( INPUT_MODE )); then
			local fw=$(( TW - 1 )) start=0 vis cpos before cch after used
			(( INPUT_POS > fw - 1 )) && start=$(( INPUT_POS - fw + 1 ))
			vis="${INPUT_BUF:start:fw}"
			cpos=$(( INPUT_POS - start ))
			before="${vis:0:cpos}"
			cch="${vis:cpos:1}"
			after="${vis:cpos+1}"
			[[ -z "$cch" ]] && cch=" "
			used=$(( ${#before} + 1 + ${#after} ))
			spaces $(( TW - used ))
			out+="${ESC}[${r};${c0}H${C_BOX}${B_V} ${C_INPUT}${before}${ESC}[7m${cch}${ESC}[27m${after}${REPLY}${C_BOX} ${B_V}"
		else
			if (( i == SEL )); then
				text="$MARK ${MENU_ITEMS[i]}"
			else
				text="  ${MENU_ITEMS[i]}"
			fi
			trunc "$text" "$TW"
			padr "$REPLY" "$TW"
			if (( i == SEL )); then
				out+="${ESC}[${r};${c0}H${C_BOX}${B_V}${C_SEL} ${REPLY} ${C_BOX}${B_V}"
			else
				out+="${ESC}[${r};${c0}H${C_BOX}${B_V} ${REPLY} ${B_V}"
			fi
		fi
		(( r++ ))
	done

	# separator
	
	
	out+="${ESC}[${r};${c0}H${C_BOX}${B_ML}${hl}${B_MR}"
	
	(( r++ ))

	# footer
	
	
	if (( n > VIS && ! INPUT_MODE )); then
		pos="[$(( SEL + 1 ))/$n]"
		avail=$(( TW - ${#pos} - 1 ))
		trunc "$MENU_FOOTER" "$avail"
		
		
		padr "$REPLY" "$avail"
		
		text="$REPLY $pos"
	else
		trunc "$MENU_FOOTER" "$TW"
		
		padr "$REPLY" "$TW"
		text="$REPLY"
	fi
	out+="${ESC}[${r};${c0}H${C_BOX}${B_V} ${text} ${B_V}"
	(( r++ ))

	
	
	# bottom border
	
	out+="${ESC}[${r};${c0}H${C_BOX}${B_BL}${hl}${B_BR}${C_RESET}"

	printf '%s' "$out"
}

# menu_run
menu_run() {
	SEL="${1:-0}"
	TOP=0
	local n=${#MENU_ITEMS[@]} sz_last
	MENU_CHOICE=-1
	MENU_KEY=""
	(( SEL >= n )) && SEL=$(( n - 1 ))
	(( SEL < 0 )) && SEL=0

	draw_menu
	sz_last="$ROWS $COLS"

	while true; do
		read_key nav
		case "$KEY" in
			UP)    SEL=$(( (SEL + n - 1) % n )) ;;
			DOWN)  SEL=$(( (SEL + 1) % n )) ;;
			HOME)  SEL=0 ;;
			END)   SEL=$(( n - 1 )) ;;
			PGUP)  SEL=$(( SEL - VIS )); (( SEL < 0 )) && SEL=0 ;;
			PGDN)  SEL=$(( SEL + VIS )); (( SEL > n - 1 )) && SEL=$(( n - 1 )) ;;
			ENTER|RIGHT)
				MENU_CHOICE=$SEL
				MENU_KEY=$KEY
				return 0
				;;
			ESC|QUIT|LEFT|BACKSPACE|DOT)
				MENU_CHOICE=-1
				MENU_KEY=$KEY
				return 0
				;;
			EOF)
				MENU_CHOICE=-1
				MENU_KEY=QUIT
				return 0
				;;
			TIMEOUT)
				get_size
				if [[ "$ROWS $COLS" != "$sz_last" ]]; then
					sz_last="$ROWS $COLS"
				else
					continue
				fi
				;;
			*) continue ;;
		esac
		draw_menu
	done
}

# message_box 
message_box() {
	local title="$1" kind="$2" text="$3"
	calc_layout
	MENU_TITLE="$title"
	case "$kind" in
		err) TITLE_COLOR="$C_TITLE_ERR" ;;
		ok)  TITLE_COLOR="$C_TITLE_OK" ;;
		*)   TITLE_COLOR="$C_TITLE_DEFAULT" ;;
	esac
	mapfile -t MENU_INFO < <(printf '%s\n' "$text" | fold -s -w "$TW")
	MENU_ITEMS=("OK")
	MENU_FOOTER="Enter: close"
	menu_run 0
	TITLE_COLOR="$C_TITLE_DEFAULT"
}

# confirm TITLE TEXT 
confirm() {
	calc_layout
	MENU_TITLE="$1"
	mapfile -t MENU_INFO < <(printf '%s\n' "$2" | fold -s -w "$TW")
	MENU_ITEMS=("No, cancel" "Yes, continue")
	MENU_FOOTER="Up/Down: move   Enter: select"
	menu_run 0
	(( MENU_CHOICE == 1 ))
}

# edit_line TITLE LABEL DEFAULT
edit_line() {
	local title="$1" label="$2" buf="${3:-}" pos cp x q rc=0
	local -a matches
	pos=${#buf}

	calc_layout
	MENU_TITLE="$title"
	mapfile -t MENU_INFO < <(printf '%s\n' "$label" | fold -s -w "$TW")
	MENU_ITEMS=("")
	MENU_FOOTER="Enter: accept  Esc: cancel  Tab: complete  Ctrl-U: clear"
	INPUT_MODE=1
	SEL=0
	TOP=0

	while true; do
		INPUT_BUF="$buf"
		INPUT_POS=$pos
		draw_menu
		read_key text
		case "$KEY" in
			ENTER)     INPUT_RESULT="$buf"; rc=0; break ;;
			ESC|EOF)   INPUT_RESULT="";     rc=1; break ;;
			LEFT)      (( pos > 0 )) && (( pos-- )) ;;
			RIGHT)     (( pos < ${#buf} )) && (( pos++ )) ;;
			HOME)      pos=0 ;;
			END)       pos=${#buf} ;;
			CLEAR)     buf=""; pos=0 ;;
			BACKSPACE)
				if (( pos > 0 )); then
					buf="${buf:0:pos-1}${buf:pos}"
					(( pos-- ))
				fi
				;;
			DELETE)
				if (( pos < ${#buf} )); then
					buf="${buf:0:pos}${buf:pos+1}"
				fi
				;;
			TAB)
				if [[ -n "$buf" ]]; then
					q="${buf/#\~/$REAL_HOME}"
					mapfile -t matches < <(compgen -d -- "$q" 2>/dev/null)
					if (( ${#matches[@]} == 1 )); then
						buf="${matches[0]}/"
						pos=${#buf}
					elif (( ${#matches[@]} > 1 )); then
						cp="${matches[0]}"
						for x in "${matches[@]}"; do
							while [[ "$x" != "$cp"* ]]; do cp="${cp%?}"; done
						done
						if (( ${#cp} > ${#q} )); then
							buf="$cp"
							pos=${#buf}
						fi
					fi
				fi
				;;
			CHAR)
				buf="${buf:0:pos}${KEY_CHAR}${buf:pos}"
				(( pos++ ))
				;;
		esac
	done

	INPUT_MODE=0
	return $rc
}




# ------------ Configuration ------------

SOURCE_DIRS=()
BACKUP_DIR=""

BACKUP_PREFIX="backup"
DATE_FORMAT="%Y-%m-%d_%H-%M-%S"
KEEP_LAST=0

# a flag varible for check the last configuration has backed up or not 
CONFIG_BACKED_UP=0


# a flag varible for check the configuration has the source dir's or not
CFG_HAS_SOURCE_DIRS=0

# a flag varible for check the configuration has the backup dir or not
CFG_HAS_BACKUP_DIR=0



load_config() {
	unset SOURCE_DIRS BACKUP_DIR BACKUP_PREFIX DATE_FORMAT KEEP_LAST

	if [[ -f "$CONFIG_FILE" ]]; then
		source "$CONFIG_FILE"
	fi

	
	CFG_HAS_SOURCE_DIRS=0

	CFG_HAS_BACKUP_DIR=0
	

	# check for SOURCE_DIRS have data(dir's) or not 
	if declare -p SOURCE_DIRS >/dev/null 2>&1; then
		CFG_HAS_SOURCE_DIRS=1
	else
		SOURCE_DIRS=()
	fi 
	

	[[ -n "${BACKUP_DIR:-}" ]] && CFG_HAS_BACKUP_DIR=1

	BACKUP_PREFIX="${BACKUP_PREFIX:-backup}"
	DATE_FORMAT="${DATE_FORMAT:-%Y-%m-%d_%H-%M-%S}"
	KEEP_LAST="${KEEP_LAST:-0}"
	[[ -n "${BACKUP_DIR:-}" ]] || BACKUP_DIR="$SCRIPT_DIR/Archon_Backups"
}



write_config() {
	local d
	printf '# =============================\n'
	printf '# Archon\n'
	printf '# Version: %s\n' "$ARCHON_VERSION"
	printf '# =============================\n'
	printf '# Written by Archon - you can still edit this file by hand.\n\n'
	printf '# Required: directories to backup (absolute paths)\n'

	if (( ${#SOURCE_DIRS[@]} == 0 )); then
		printf 'SOURCE_DIRS=()\n'
	else
		printf 'SOURCE_DIRS=(\n'
		for d in "${SOURCE_DIRS[@]}"; do
			printf '\t%s\n' "$(shq "$d")"
		done
		printf ')\n'

	fi
	printf '\n# Required: where backup archives are stored\n'
	printf 'BACKUP_DIR=%s\n' "$(shq "$BACKUP_DIR")"

	printf '\n# Optional: archive filename prefix (letters, digits, . _ - only)\n'
	printf 'BACKUP_PREFIX=%s\n' "$(shq "$BACKUP_PREFIX")"

	printf '\n# Optional: timestamp format used in the filename (see "man date")\n'
	printf 'DATE_FORMAT=%s\n' "$(shq "$DATE_FORMAT")"

	printf '\n# Optional: keep only the newest N archives (0 = keep everything)\n'
	if [[ "$KEEP_LAST" =~ ^[0-9]+$ ]]; then
		printf 'KEEP_LAST=%s\n' "$KEEP_LAST"
	else
		printf 'KEEP_LAST=%s\n' "$(shq "$KEEP_LAST")"
	fi
}




save_config() {
	local tmp 
	mkdir -p "$CONFIG_DIR" 2>/dev/null

	# keep a copy of the last configuration
	if [[ -f "$CONFIG_FILE" && $CONFIG_BACKED_UP -eq  0 ]]; then
		cp -p "$CONFIG_FILE" "$CONFIG_FILE.bak" 2>/dev/null && CONFIG_BACKED_UP=1
	fi

	if ! tmp="$(mktemp "$CONFIG_DIR/.Archon.conf.XXXXXX" 2>/dev/null)"; then
		message_box "Cannot save setiing" err "Could not write to $CONFIG_DIR. Check the premissions of this directory."
		return 1

	fi




	if write_config > "$tmp" && chmod 644 "$tmp" && mv -f  "$tmp" "$CONFIG_FILE"; then
		fix_owner "$CONFIG_DIR" "$CONFIG_FILE" "$CONFIG_FILE.bak"
		return 0
	fi




	rm -f "$tmp"
	message_box "Cannot save settings" err "Writing $CONFIG_FILE failed."  
	return 1
}



is_inside() {
	[[ "$1" == "$2" || "$1" == "$2/"* ]]
}



# what directories are going to backup list
add_source() {
	local p s bd
	p="$(normalize_path "$1")"

	if [[ ! -d "$p" ]]; then
		message_box "Not a directory" err "$p is not an existing directory."
		return 1
	fi

	if [[ "$p" == "/" ]]; then
		message_box "Not allowed" err "Backing up the root directory (/) is not supported"
		return 1
	fi
	for s in "${SOURCE_DIRS[@]}"; do 
		if [[ "$s" == "$p" ]]; then
			message_box "Already added" info "$p is already in the backup list."
			return 1
		fi
	done


	if [[ -n "$BACKUP_DIR" ]]; then
		bd="$(normalize_path "$BACKUP_DIR")"
		if is_inside "$bd" "$p"; then
			message_box "Not allowed" err  "The backup destination ($bd) is inside this directory. Change the destination first or pick another directory."
			return 1
		fi
	fi
	
	SOURCE_DIRS+=("$p")
	save_config
}




set_backup_dir() {
	local p s
	p="$(normalize_path "$1")"

	if [[ "$p" == "/" ]]; then
		message_box "Not allowed" err "The root directory (/) cannot be used as the backup destintaion"
		return 1
	fi
	if [[ -e "$p" && ! -d "$p" ]]; then
		message_box "Not a directory" err "$p exists but is not a directory."
		return 1
	fi
	for s in  "${SOURCE_DIRS[@]}"; do
		if is_inside "$p" "$s"; then
			message_box "Not allowed" err "This location is inside a directory you back up ($s). Pick a diffrent destination."
			return 1
		fi
	done
	BACKUP_DIR="$p"
	save_config
	
}


# ------------- Directory browser ----------
SUBDIRS=()
PICKED_DIR=""
INPUT_RESULT=""

list_subdirs() {  # list_subdirs DIR SHOW_HIDDEN  ->  SUBDIRS
	local dir="$1" hidden="$2" d had_null=0 had_dot=0
	SUBDIRS=()
	shopt -q nullglob && had_null=1
	shopt -q dotglob && had_dot=1
	shopt -s nullglob
	if (( hidden )); then shopt -s dotglob; else shopt -u dotglob; fi
	for d in "$dir"/*/; do
		d="${d%/}"
		SUBDIRS+=("${d##*/}")
	done
	(( had_null )) || shopt -u nullglob
	if (( had_dot )); then shopt -s dotglob; else shopt -u dotglob; fi
}




# browse_dir MODE(source|dest) START_DIR  ->  PICKED_DIR; returns 1 if cancelled
browse_dir() {
	local mode="$1" cur focus="" hidden=0 sel i act name p
	cur="$(normalize_path "$2")"
	while [[ ! -d "$cur" && "$cur" != "/" ]]; do
		cur="$(dirname "$cur")"
	done
	PICKED_DIR=""

	while true; do
		list_subdirs "$cur" "$hidden"

		MENU_ITEMS=()
		ACT=()
		MENU_ITEMS+=("[ Use this directory ]");  ACT+=("select")
		if [[ "$cur" != "/" ]]; then
			MENU_ITEMS+=("[ .. Go up one level ]"); ACT+=("up")
		fi
		MENU_ITEMS+=("[ Type a path... ]");      ACT+=("type")
		if [[ "$mode" == "dest" ]]; then
			MENU_ITEMS+=("[ + New folder here ]"); ACT+=("new")
		fi
		for name in "${SUBDIRS[@]}"; do
			MENU_ITEMS+=("$name/")
			ACT+=("dir:$name")
		done

		sel=0
		if [[ -n "$focus" ]]; then
			for i in "${!ACT[@]}"; do
				if [[ "${ACT[i]}" == "dir:$focus" ]]; then sel=$i; break; fi
			done
			focus=""
		fi

		calc_layout
		fit_path "$cur" $(( TW - 8 ))
		if [[ "$mode" == "source" ]]; then
			MENU_TITLE="Choose a directory to back up"
		else
			MENU_TITLE="Choose where backups are saved"
		fi
		MENU_INFO=("Folder: $REPLY")
		(( hidden )) && MENU_INFO+=("(hidden folders are shown)")
		if [[ ! -r "$cur" || ! -x "$cur" ]]; then
			MENU_INFO+=("(cannot read this directory)")
		fi
		MENU_FOOTER="Enter: open  Backspace: up  .: hidden  Esc: cancel"

		menu_run "$sel"

		if (( MENU_CHOICE < 0 )); then
			case "$MENU_KEY" in
				ESC|QUIT) return 1 ;;
				LEFT|BACKSPACE)
					if [[ "$cur" != "/" ]]; then
						focus="${cur##*/}"
						cur="$(dirname "$cur")"
					fi
					;;
				DOT) hidden=$(( 1 - hidden )) ;;
			esac
			continue
		fi


		act="${ACT[MENU_CHOICE]}"
		case "$act" in
			select)
				PICKED_DIR="$cur"
				return 0
				;;
			up)
				focus="${cur##*/}"
				cur="$(dirname "$cur")"
				;;
			dir:*)
				cur="${cur%/}/${act#dir:}"
				;;
			type)
				if edit_line "Type a path" "Enter the full path of a directory." "${cur%/}/"; then
					[[ -z "${INPUT_RESULT// /}" ]] && continue
					p="$(normalize_path "$INPUT_RESULT")"
					if [[ "$mode" == "source" && ! -d "$p" ]]; then
						message_box "Not a directory" err "$p is not an existing directory."
						continue
					fi
					PICKED_DIR="$p"
					return 0
				fi
				;;
			new)
				if edit_line "New folder" "Name of the new folder to create in $cur" ""; then
					name="$INPUT_RESULT"
					[[ -z "$name" ]] && continue
					if [[ "$name" == */* || "$name" == "." || "$name" == ".." ]]; then
						message_box "Invalid name" err "A folder name cannot contain / or be . or .."
						continue
					fi
					if mkdir -- "${cur%/}/$name" 2>/dev/null; then
						fix_owner "${cur%/}/$name"
						cur="${cur%/}/$name"
					else
						message_box "Cannot create folder" err "Could not create ${cur%/}/$name (check the permissions)."
					fi
				fi
				;;
		esac
	done
}







# ---------- Logging ----------

LOGGING_READY=0
LOG_FILE=""
LOG_NOTICE=""

# Give ownership back to the real user when started with sudo (recursive)
fix_owner_r() {
	if [[ $EUID -eq 0 && -n "${SUDO_USER:-}" ]]; then
		chown -R "$SUDO_USER":"$(id -gn "$SUDO_USER")" "$@" 2>/dev/null || true
	fi
}



# Creates Archon_Logs (or a per-user fallback in /tmp) the first time it is needed
init_logging() {
	(( LOGGING_READY )) && return 0
	LOGGING_READY=1
	LOG_FILE="$LOG_DIR/archon_$(date +"%Y-%m-%d").log"

	if mkdir -p "$LOG_DIR" 2>/dev/null && touch "$LOG_FILE" 2>/dev/null; then
		fix_owner_r "$LOG_DIR"
		return 0
	fi

	local fallback_dir fallback_file
	fallback_dir="${TMPDIR:-/tmp}/Archon_Logs_$(id -u)"
	fallback_file="$fallback_dir/archon_$(date +"%Y-%m-%d").log"

	if mkdir -p "$fallback_dir" 2>/dev/null && touch "$fallback_file" 2>/dev/null; then
		LOG_NOTICE="Cannot write to $LOG_DIR. Logging to $fallback_file instead."
		LOG_DIR="$fallback_dir"
		LOG_FILE="$fallback_file"
		return 0
	fi

	LOG_NOTICE="File logging is disabled (no writable log location)."
	LOG_FILE=""
}




write_log() {
	[[ -n "$LOG_FILE" ]] || return 0
	printf '%s [%s] %s\n' "$(date +"%Y-%m-%d %H:%M:%S")" "$1" "$2" 2>/dev/null >> "$LOG_FILE" || true
}

BK_MODE="plain"      # plain = print to the terminal, tui = show inside the menu
BK_LINES=()
BK_TITLE=""
BK_PARTIAL=""

# Progress box shown inside the menu while a backup runs
draw_progress() {
	calc_layout
	local keep=$(( ROWS - 12 )) total=${#BK_LINES[@]} start=0 i
	(( keep < 3 )) && keep=3
	(( total > keep )) && start=$(( total - keep ))
	MENU_TITLE="$BK_TITLE"
	MENU_INFO=()
	for (( i = start; i < total; i++ )); do
		MENU_INFO+=("${BK_LINES[i]}")
	done
	MENU_ITEMS=()
	MENU_FOOTER="Please wait..."
	SEL=0
	TOP=0
	draw_menu
}

# emit LEVEL MESSAGE: write to the log file and show it (terminal or menu box)
emit() {
	local level="$1" msg="$2" col="" rst="" stream=1
	write_log "$level" "$msg"

	if [[ "$BK_MODE" == "tui" ]]; then
		BK_LINES+=("[$level] $msg")
		draw_progress
		return 0
	fi

	case "$level" in
		WARN|ERROR) stream=2 ;;
	esac
	if [[ -t $stream && -z "${NO_COLOR:-}" ]]; then
		case "$level" in
			INFO)  col="$P_BLUE" ;;
			OK)    col="$P_GREEN" ;;
			WARN)  col="$P_YELLOW" ;;
			ERROR) col="$P_RED" ;;
		esac
		rst="$P_RESET"
	fi
	if (( stream == 2 )); then
		printf '%s[%s]%s %s\n' "$col" "$level" "$rst" "$msg" >&2
	else
		printf '%s[%s]%s %s\n' "$col" "$level" "$rst" "$msg"
	fi
}

flush_log_notice() {
	if [[ -n "$LOG_NOTICE" ]]; then
		emit WARN "$LOG_NOTICE"
		LOG_NOTICE=""
	fi
}



# ---------- Backup engine ----------

ENG_DATE=""
ENG_KEEP=0
VALIDATED_DIRS=()
RESOLVED_BACKUP_DIR=""
BACKUP_FILE=""

engine_prepare() {
	if (( ${#SOURCE_DIRS[@]} == 0 )); then
		emit ERROR "No source directories configured."
		return 1
	fi

	if [[ ! "$BACKUP_PREFIX" =~ ^[A-Za-z0-9._-]+$ ]]; then
		emit ERROR "BACKUP_PREFIX may only contain letters, digits, '.', '_' and '-': $BACKUP_PREFIX"
		return 1
	fi

	ENG_DATE="$(date +"$DATE_FORMAT")"
	if [[ -z "$ENG_DATE" || "$ENG_DATE" =~ [[:space:]/] ]]; then
		emit ERROR "DATE_FORMAT produces an invalid filename part: $DATE_FORMAT"
		return 1
	fi

	if [[ ! "$KEEP_LAST" =~ ^[0-9]+$ ]]; then
		emit ERROR "KEEP_LAST must be a non-negative integer: $KEEP_LAST"
		return 1
	fi
	# Force base 10 (so values like 08 are not read as octal)
	ENG_KEEP=$(( 10#$KEEP_LAST ))
	return 0
}


engine_validate_sources() {
	VALIDATED_DIRS=()
	local dir real
	for dir in "${SOURCE_DIRS[@]}"; do
		if [[ ! -d "$dir" ]]; then
			emit ERROR "Source directory not found: $dir"
			return 1
		fi

		real="$(realpath -e -- "$dir")"
		if [[ "$real" == "/" ]]; then
			emit ERROR "Backing up the root directory is not supported."
			return 1
		fi

		VALIDATED_DIRS+=("$real")
		emit INFO "Source directory: $real"
	done
	return 0
}



# Checks the destination is not inside a source BEFORE creating anything
engine_make_backup_dir() {
	local want dir created=0
	want="$(realpath -m -- "$BACKUP_DIR")"

	for dir in "${VALIDATED_DIRS[@]}"; do
		if [[ "$want" == "$dir" || "$want" == "$dir/"* ]]; then
			emit ERROR "Backup directory is inside a source directory: $dir"
			return 1
		fi
	done

	[[ -d "$want" ]] || created=1
	if ! mkdir -p -- "$want" 2>/dev/null; then
		emit ERROR "Cannot create backup directory: $want"
		return 1
	fi

	RESOLVED_BACKUP_DIR="$(realpath -e -- "$want")"
	BACKUP_FILE="$RESOLVED_BACKUP_DIR/${BACKUP_PREFIX}_${ENG_DATE}.tar.gz"

	# Only change ownership of a directory we just created
	if (( created )); then
		fix_owner "$RESOLVED_BACKUP_DIR"
	fi

	emit INFO "Backup directory: $RESOLVED_BACKUP_DIR"
	return 0
}



engine_create() {
	local err_file tar_rc line
	emit INFO "Starting backup ..."

	err_file="$(mktemp 2>/dev/null)" || err_file="/dev/null"
	BK_PARTIAL="$BACKUP_FILE"
	tar -czf "$BACKUP_FILE" -C / -- "${VALIDATED_DIRS[@]#/}" 2>"$err_file"
	tar_rc=$?

	# tar's messages are logged instead of being printed over the menu
	if [[ -s "$err_file" ]]; then
		while IFS= read -r line; do
			emit WARN "tar: $line"
		done < <(head -n 5 "$err_file")
	fi
	[[ "$err_file" == "/dev/null" ]] || rm -f -- "$err_file"

	# tar exit codes: 0 = ok, 1 = some files changed while being read, 2+ = fatal
	if (( tar_rc > 1 )); then
		emit ERROR "tar failed with exit code $tar_rc."
		rm -f -- "$BACKUP_FILE"
		BK_PARTIAL=""
		return 1
	fi
	if (( tar_rc == 1 )); then
		emit WARN "Some files changed while they were being archived."
	fi

	BK_PARTIAL=""
	fix_owner "$BACKUP_FILE"
	emit OK "Backup archive created."
	return 0
}


engine_verify() {
	emit INFO "Verifying backup archive ..."
	if [[ ! -s "$BACKUP_FILE" ]]; then
		emit ERROR "Backup archive is missing or empty."
		rm -f -- "$BACKUP_FILE"
		return 1
	fi

	if tar -tzf "$BACKUP_FILE" >/dev/null 2>&1; then
		emit OK "Backup archive verified successfully."
		return 0
	fi

	emit ERROR "Backup archive verification failed."
	rm -f -- "$BACKUP_FILE"
	return 1
}



engine_retention() {
	(( ENG_KEEP > 0 )) || return 0

	emit INFO "Retention: keeping the newest $ENG_KEEP archive(s) named ${BACKUP_PREFIX}_*.tar.gz"

	local entry file count=0 removed=0
	while IFS= read -r -d '' entry; do
		file="${entry#* }"
		count=$((count + 1))

		(( count > ENG_KEEP )) || continue
		[[ "$file" != "$BACKUP_FILE" ]] || continue   # never delete the new archive

		if rm -f -- "$file"; then
			emit INFO "Removed old backup: $file"
			removed=$((removed + 1))
		else
			emit WARN "Could not remove old backup: $file"
		fi
	done < <(find "$RESOLVED_BACKUP_DIR" -maxdepth 1 -type f -name "${BACKUP_PREFIX}_*.tar.gz" -printf '%T@ %p\0' | sort -z -rn)

	emit INFO "Retention finished: $removed removed"
	return 0
}

# Runs the whole backup; returns 0 on success, 1 on failure
engine_run() {
	local rc=0
	emit INFO "Starting Archon."

	engine_prepare \
		&& engine_validate_sources \
		&& engine_make_backup_dir \
		&& engine_create \
		&& engine_verify \
		&& engine_retention \
		|| rc=1

	if (( rc == 0 )); then
		emit OK "Backup completed successfully!"
		emit INFO "Backup file: $BACKUP_FILE"
	fi
	return $rc

}


# Headless entry point (--run): same checks and messages, no menu
headless_main() {
	BK_MODE="plain"
	init_logging
	flush_log_notice

	if [[ ! -f "$CONFIG_FILE" ]]; then
		emit ERROR "Configuration file not found: $CONFIG_FILE"
		exit 1
	fi
	load_config

	if (( ! CFG_HAS_SOURCE_DIRS )); then
		emit ERROR "SOURCE_DIRS is not defined in configuration."
		exit 1
	fi
	if (( ${#SOURCE_DIRS[@]} == 0 )); then
		emit ERROR "No source directories configured."
		exit 1
	fi
	if (( ! CFG_HAS_BACKUP_DIR )); then
		emit ERROR "BACKUP_DIR is not defined in configuration."
		exit 1
	fi

	engine_run
	exit $?
}


# ---------- Screens ----------

sources_menu() {
	local sel=0 act i idx start new=()

	while true; do
		MENU_TITLE="Directories to back up"
		if (( ${#SOURCE_DIRS[@]} == 0 )); then
			MENU_INFO=("Nothing selected yet. Add at least one directory.")
		else
			MENU_INFO=("Select a directory in the list to remove it.")
		fi
		calc_layout
		MENU_ITEMS=()
		ACT=()
		for i in "${!SOURCE_DIRS[@]}"; do
			fit_path "${SOURCE_DIRS[i]}" $(( TW - 4 ))
			MENU_ITEMS+=("$REPLY")
			ACT+=("rm:$i")
		done
		MENU_ITEMS+=("+ Add a directory...");  ACT+=("add")
		MENU_ITEMS+=("< Back");                ACT+=("back")
		MENU_FOOTER="Up/Down: move  Enter: select  Esc: back"

		menu_run "$sel"

		if (( MENU_CHOICE < 0 )); then
			case "$MENU_KEY" in
				ESC|QUIT|LEFT|BACKSPACE) return 0 ;;
				*) continue ;;
			esac
		fi
		sel=$MENU_CHOICE
		act="${ACT[MENU_CHOICE]}"

		case "$act" in
			back) return 0 ;;
			add)
				start="$REAL_HOME"
				if (( ${#SOURCE_DIRS[@]} > 0 )); then
					start="$(dirname "${SOURCE_DIRS[${#SOURCE_DIRS[@]}-1]}")"
				fi
				if browse_dir source "$start"; then
					add_source "$PICKED_DIR"
				fi
				;;
			rm:*)
				idx="${act#rm:}"
				if confirm "Remove directory" "Remove ${SOURCE_DIRS[idx]} from the backup list?"; then
					new=()
					for i in "${!SOURCE_DIRS[@]}"; do
						(( i == idx )) || new+=("${SOURCE_DIRS[i]}")
					done
					SOURCE_DIRS=("${new[@]}")
					save_config
					(( sel > 0 )) && (( sel-- ))
				fi
				;;
		esac
	done
}





choose_destination() {
	if browse_dir dest "$BACKUP_DIR"; then
		set_backup_dir "$PICKED_DIR"
	fi
}

settings_menu() {
	local sel=0 act v example

	while true; do
		MENU_TITLE="Settings"
		example="$(date +"$DATE_FORMAT" 2>/dev/null)"
		MENU_INFO=("Archive name:  ${BACKUP_PREFIX}_${example}.tar.gz")
		MENU_ITEMS=()
		ACT=()
		MENU_ITEMS+=("Filename prefix : $BACKUP_PREFIX");  ACT+=("prefix")
		MENU_ITEMS+=("Date format     : $DATE_FORMAT");    ACT+=("date")
		if [[ "$KEEP_LAST" =~ ^[0-9]+$ ]] && (( 10#$KEEP_LAST == 0 )); then
			MENU_ITEMS+=("Keep last       : off (keep all backups)")
		else
			MENU_ITEMS+=("Keep last       : $KEEP_LAST newest backups")
		fi
		ACT+=("keep")
		MENU_ITEMS+=("< Back");                            ACT+=("back")
		MENU_FOOTER="Up/Down: move  Enter: change  Esc: back"

		menu_run "$sel"

		if (( MENU_CHOICE < 0 )); then
			case "$MENU_KEY" in
				ESC|QUIT|LEFT|BACKSPACE) return 0 ;;
				*) continue ;;
			esac
		fi
		sel=$MENU_CHOICE
		act="${ACT[MENU_CHOICE]}"

		case "$act" in
			back) return 0 ;;
			prefix)
				if edit_line "Filename prefix" "Letters, digits, '.', '_' and '-' only." "$BACKUP_PREFIX"; then
					v="$INPUT_RESULT"
					if [[ -z "$v" ]]; then
						:
					elif [[ "$v" =~ ^[A-Za-z0-9._-]+$ ]]; then
						BACKUP_PREFIX="$v"
						save_config
					else
						message_box "Invalid prefix" err "Use only letters, digits, '.', '_' and '-' (no spaces or slashes)."
					fi
				fi
				;;
			date)
				if edit_line "Date format" "Format for the timestamp in the filename (see 'man date'). No spaces or slashes." "$DATE_FORMAT"; then
					v="$INPUT_RESULT"
					example="$(date +"$v" 2>/dev/null)"
					if [[ -z "$v" ]]; then
						:
					elif [[ -z "$example" || "$example" =~ [[:space:]/] ]]; then
						message_box "Invalid date format" err "That format produces an unusable filename ('$example'). Avoid spaces and slashes."
					else
						DATE_FORMAT="$v"
						save_config
					fi
				fi
				;;
			keep)
				if edit_line "Keep last" "Number of newest archives to keep. 0 keeps everything (retention off)." "$KEEP_LAST"; then
					v="$INPUT_RESULT"
					if [[ -z "$v" ]]; then
						:
					elif [[ "$v" =~ ^[0-9]+$ ]]; then
						KEEP_LAST=$(( 10#$v ))
						save_config
					else
						message_box "Invalid number" err "Enter a whole number (0 or more)."
					fi
				fi
				;;
		esac
	done
}

view_log() {
	local latest n=12 lines=()
	latest="$(ls -1 "$LOG_DIR"/archon_*.log 2>/dev/null | tail -n 1)"

	if [[ -z "$latest" ]]; then
		message_box "Latest log" info "No log files yet. Run a backup first."
		return
	fi

	calc_layout
	n=$(( ROWS - 12 ))
	(( n > 20 )) && n=20
	(( n < 3 )) && n=3
	mapfile -t lines < <(tail -n "$n" "$latest")

	MENU_TITLE="${latest##*/}"
	MENU_INFO=("${lines[@]}")
	MENU_ITEMS=("Close")
	MENU_FOOTER="Enter: close"
	TITLE_COLOR="$C_TITLE_DEFAULT"
	menu_run 0
}

run_backup() {
	local rc i total start keep

	if (( ${#SOURCE_DIRS[@]} == 0 )); then
		message_box "Nothing to back up" err "Add at least one directory first (Choose directories to back up)."
		return
	fi
	save_config || return

	BK_MODE="tui"
	BK_LINES=()
	BK_TITLE="Backup in progress"
	TITLE_COLOR="$C_TITLE_DEFAULT"

	init_logging
	flush_log_notice
	engine_run
	rc=$?
	BK_MODE="plain"

	# final result box
	calc_layout
	keep=$(( ROWS - 14 ))
	(( keep < 3 )) && keep=3
	total=${#BK_LINES[@]}
	start=0
	(( total > keep )) && start=$(( total - keep ))
	MENU_INFO=()
	for (( i = start; i < total; i++ )); do
		MENU_INFO+=("${BK_LINES[i]}")
	done
	if (( rc == 0 )); then
		MENU_TITLE="Backup finished"
		TITLE_COLOR="$C_TITLE_OK"
		fit_path "$BACKUP_FILE" $(( TW - 9 ))
		MENU_INFO+=("" "Archive: $REPLY")
	else
		MENU_TITLE="Backup failed"
		TITLE_COLOR="$C_TITLE_ERR"
	fi
	MENU_ITEMS=("Back to the menu")
	MENU_FOOTER="Enter: back to the menu"
	menu_run 0
	TITLE_COLOR="$C_TITLE_DEFAULT"
}

main_menu() {
	local sel=0 act i count dest suffix

	while true; do
		calc_layout
		count=${#SOURCE_DIRS[@]}

		MENU_TITLE="ARCHON $ARCHON_VERSION  -  Backup Manager"
		MENU_INFO=()
		if (( count == 0 )); then
			MENU_INFO+=("Back up : (nothing selected yet)")
		else
			if (( count == 1 )); then
				MENU_INFO+=("Back up : 1 directory")
			else
				MENU_INFO+=("Back up : $count directories")
			fi
			for (( i = 0; i < count && i < 3; i++ )); do
				fit_path "${SOURCE_DIRS[i]}" $(( TW - 4 ))
				MENU_INFO+=("    $REPLY")
			done
			if (( count > 3 )); then
				MENU_INFO+=("    ... and $(( count - 3 )) more")
			fi
		fi
		dest="$BACKUP_DIR"
		suffix=""
		[[ -d "$dest" ]] || suffix=" (new)"
		fit_path "$dest" $(( TW - 10 - ${#suffix} ))
		MENU_INFO+=("Save to : $REPLY$suffix")

		MENU_ITEMS=(
			"Run backup now"
			"Choose directories to back up"
			"Choose where backups are saved"
			"Settings (name, date format, retention)"
			"View latest log"
			"Quit"
		)
		ACT=(run sources dest settings log quit)
		MENU_FOOTER="Up/Down: move   Enter: select   q: quit"
		TITLE_COLOR="$C_TITLE_DEFAULT"

		menu_run "$sel"

		if (( MENU_CHOICE < 0 )); then
			case "$MENU_KEY" in
				ESC|QUIT) return 0 ;;
				*) continue ;;
			esac
		fi
		sel=$MENU_CHOICE
		act="${ACT[MENU_CHOICE]}"

		case "$act" in
			run)      run_backup ;;
			sources)  sources_menu ;;
			dest)     choose_destination ;;
			settings) settings_menu ;;
			log)      view_log ;;
			quit)     return 0 ;;
		esac
	done
}


# ---------- Start ----------

if [[ "$MODE" == "run" ]]; then
	headless_main
fi

load_config
term_enter
main_menu
term_leave
printf '%s\n' "Archon menu closed."
