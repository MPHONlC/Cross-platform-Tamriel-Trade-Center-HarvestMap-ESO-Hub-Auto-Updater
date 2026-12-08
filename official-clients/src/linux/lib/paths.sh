unset LD_PRELOAD; unset LD_LIBRARY_PATH; unset STEAM_LD_PRELOAD
is_steamos() {
    [ -r /etc/os-release ] || return 1
    ( . /etc/os-release 2>/dev/null; case "${ID:-}${ID_LIKE:-}" in *steamos*) exit 0 ;; *) exit 1 ;; esac )
}
APP_VERSION="2026.11.17.17.26"; OS_TYPE=$(uname -s); TARGET_DIR="$HOME/Documents"
LOCK_ID="ltoc"
OS_BRAND="Linux"
TARGET_DIR="$TARGET_DIR/${OS_BRAND}_Tamriel_Official_Clients"

DB_DIR="$TARGET_DIR/Database"; LOG_DIR="$TARGET_DIR/Logs"
SNAP_DIR="$TARGET_DIR/Snapshots"; TEMP_DIR_ROOT="$TARGET_DIR/Temp"
PREFIX_DIR="$TARGET_DIR/WinePrefix"
mkdir -p "$DB_DIR" "$LOG_DIR" "$SNAP_DIR" "$TEMP_DIR_ROOT"
rm -f "$TARGET_DIR"/*.tmp "$TARGET_DIR"/*.out 2>/dev/null

CONFIG_FILE="$TARGET_DIR/ltoc_settings.conf"; DB_FILE="$DB_DIR/LTTC_Database.db"
LOG_FILE="$LOG_DIR/LTOC.log"
LAST_SCAN_FILE="$LOG_DIR/LTOC_LastScan.log"; UI_STATE_FILE="$LOG_DIR/LTOC_Display_State.log"
APP_TITLE="$OS_BRAND Tamriel Official Clients v$APP_VERSION"
SCRIPT_NAME="${OS_BRAND}_Tamriel_Official_Clients.sh"
