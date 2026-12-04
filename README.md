# Archon

**Archon** is a simple, safe Bash script that backs up one or more directories into a compressed `tar.gz` archive and verifies the result.

**Current version:** 2.4.0

> **Status:** early development. The goal is a fully automated backup tool (scheduling, retention, compression options), built step by step.

---

## Features

- Back up multiple source directories in a single archive
- Compressed output (`.tar.gz`) with a timestamped filename
- Configurable filename prefix and timestamp format
- Optional retention: keep only the newest N archives
- Interactive, centered, colored arrow-key menu (`Archon_Menu.sh`) to pick directories, destination and settings
- Automatic creation of the backup directory
- Safety checks before anything is written:
  - Configuration file and required settings exist
  - Every source directory exists
  - Backing up `/` (the root directory) is refused
  - The backup directory cannot be inside a source directory
  - Filename settings are validated (no `/`, no spaces)
- Archive verification after creation (non-empty and readable)
- Colored, leveled console output (`INFO`, `OK`, `WARN`, `ERROR`)
- Log files with timestamps, written to `Archon_Logs/`
- Works with or without `sudo`: files it creates are handed back to the invoking user
- One self-contained script: the menu and the backup engine live in a single file
- Headless mode (`--run`) for cron and scripts

---

## Requirements

- Linux
- Bash 4+
- `tar`, `gzip`, `realpath`, `find`, `sort` (GNU coreutils and findutils, available on virtually all distributions)

---

## Project Structure

```
Archon/
├── Archon_Menu.sh     # The whole program: arrow-key menu + backup engine
├── Archon_Configs/    # Configuration files
│   └── Archon.conf
├── Archon_Backups/    # Default location for backup archives
├── Archon_Logs/       # Log files (created automatically)
└── README.md
```

---

## Installation

```bash
git clone https://github.com/ShahradShayegan/Archon.git
cd Archon
chmod +x Archon_Menu.sh
```

---

## Configuration

Edit `Archon_Configs/Archon.conf`:

```bash
# Required: directories to back up (use absolute paths)
SOURCE_DIRS=("/home/user/documents" "/etc")

# Required: where backup archives will be stored
BACKUP_DIR="/home/user/Archon/Archon_Backups"

# Optional: archive filename prefix (letters, digits, . _ - only)
BACKUP_PREFIX="backup"

# Optional: timestamp format used in the filename (see `man date`)
DATE_FORMAT="%Y-%m-%d_%H-%M-%S"

# Optional: keep only the newest N archives (0 = keep everything)
KEEP_LAST=0
```

| Variable        | Required | Default             | Description                                                                          |
|-----------------|----------|---------------------|--------------------------------------------------------------------------------------|
| `SOURCE_DIRS`   | Yes      | -                   | Bash array of directories to include in the backup                                   |
| `BACKUP_DIR`    | Yes      | -                   | Destination directory for the archive                                                |
| `BACKUP_PREFIX` | No       | `backup`            | Prefix of the archive filename                                                       |
| `DATE_FORMAT`   | No       | `%Y-%m-%d_%H-%M-%S` | `date` format for the timestamp in the filename                                      |
| `KEEP_LAST`     | No       | `0` (keep all)      | Keep only the newest N archives named
