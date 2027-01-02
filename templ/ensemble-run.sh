#!/bin/sh
set -eu

SCRIPT_DIR="$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)"
ENSEMBLE_DIR="$(CDPATH= cd -- "$SCRIPT_DIR/.." && pwd)"
BASE_CONFIG_FILE="${ENSEMBLE_DIR}/basebox.conf"
LAUNCH_TEMPLATE_CONFIG_FILE="${ENSEMBLE_DIR}/BASEBOX/basebox.launch.templ.conf"
LAUNCH_CONFIG_FILE="${ENSEMBLE_DIR}/BASEBOX/basebox.launch.conf"
LINUX_DEPS_HELPER="${ENSEMBLE_DIR}/BASEBOX/ensemble-linux-deps.sh"
BASEBOX_BUILD="${BASEBOX_BUILD:-{{BASEBOX_BUILD}}}"
BASEBOX_RAISE_WINDOW="${BASEBOX_RAISE_WINDOW:-auto}"
LOG_FILE="${ENSEMBLE_DIR}/ensemble.log"
LINUX_DEPS_HELPER_LOADED="0"

log_line() {
    printf '%s\n' "$1" >> "$LOG_FILE"
}

write_start_log() {
    LOG_TIMESTAMP="$(date '+%Y-%m-%d %H:%M:%S %z' 2>/dev/null || date)"

    if [ "$#" -gt 0 ]; then
        printf '[%s] start: %s %s\n' "$LOG_TIMESTAMP" "$0" "$*" >> "$LOG_FILE"
    else
        printf '[%s] start: %s\n' "$LOG_TIMESTAMP" "$0" >> "$LOG_FILE"
    fi
}

escape_sed_replacement() {
    printf '%s' "$1" | sed 's/[\\|&]/\\&/g'
}

load_linux_deps_helper() {
    if [ -f "$LINUX_DEPS_HELPER" ]; then
        . "$LINUX_DEPS_HELPER"
        LINUX_DEPS_HELPER_LOADED="1"
    else
        log_line "deps: skipped Linux dependency check because helper is missing: $LINUX_DEPS_HELPER"
    fi
}

run_linux_runtime_deps_check() {
    if [ "$LINUX_DEPS_HELPER_LOADED" = "1" ] && command -v check_linux_runtime_deps >/dev/null 2>&1; then
        check_linux_runtime_deps
    fi
}

generate_runtime_config() {
    LAUNCH_DIR_NAME="${ENSEMBLE_DIR##*/}"
    TEMP_CONFIG_FILE="${LAUNCH_CONFIG_FILE}.tmp.$$"

    if [ -z "$LAUNCH_DIR_NAME" ]; then
        log_line "error: could not resolve launcher directory name from $ENSEMBLE_DIR"
        printf 'Error: Could not resolve launcher directory name from %s\n' "$ENSEMBLE_DIR" >&2
        exit 1
    fi

    if [ ! -f "$LAUNCH_TEMPLATE_CONFIG_FILE" ]; then
        log_line "error: missing launch template config $LAUNCH_TEMPLATE_CONFIG_FILE"
        printf 'Error: Missing launch template config at %s\n' "$LAUNCH_TEMPLATE_CONFIG_FILE" >&2
        exit 1
    fi

    if ! grep -F "{{LAUNCH_DIR_NAME}}" "$LAUNCH_TEMPLATE_CONFIG_FILE" >/dev/null 2>&1; then
        log_line "error: placeholder {{LAUNCH_DIR_NAME}} not found in launch template $LAUNCH_TEMPLATE_CONFIG_FILE"
        printf 'Error: Missing {{LAUNCH_DIR_NAME}} placeholder in launch template %s\n' "$LAUNCH_TEMPLATE_CONFIG_FILE" >&2
        exit 1
    fi

    ESCAPED_LAUNCH_DIR_NAME="$(escape_sed_replacement "$LAUNCH_DIR_NAME")"

    if ! sed -e "s|{{LAUNCH_DIR_NAME}}|$ESCAPED_LAUNCH_DIR_NAME|g" \
        "$LAUNCH_TEMPLATE_CONFIG_FILE" > "$TEMP_CONFIG_FILE"; then
        rm -f "$TEMP_CONFIG_FILE"
        log_line "error: failed to generate launch config $LAUNCH_CONFIG_FILE from template $LAUNCH_TEMPLATE_CONFIG_FILE"
        printf 'Error: Could not generate launch config at %s\n' "$LAUNCH_CONFIG_FILE" >&2
        exit 1
    fi

    if grep -F "{{LAUNCH_DIR_NAME}}" "$TEMP_CONFIG_FILE" >/dev/null 2>&1; then
        rm -f "$TEMP_CONFIG_FILE"
        log_line "error: unresolved placeholder remained in generated config $TEMP_CONFIG_FILE"
        printf 'Error: Generated launch config still contains {{LAUNCH_DIR_NAME}} in %s\n' "$LAUNCH_CONFIG_FILE" >&2
        exit 1
    fi

    if ! mv "$TEMP_CONFIG_FILE" "$LAUNCH_CONFIG_FILE"; then
        rm -f "$TEMP_CONFIG_FILE"
        log_line "error: failed to move generated launch config to $LAUNCH_CONFIG_FILE"
        printf 'Error: Could not write launch config at %s\n' "$LAUNCH_CONFIG_FILE" >&2
        exit 1
    fi

    log_line "config: generated $LAUNCH_CONFIG_FILE from template $LAUNCH_TEMPLATE_CONFIG_FILE (launch dir: $LAUNCH_DIR_NAME)"
}

focus_basebox_window() {
    if [ "$BASEBOX_RAISE_WINDOW" = "auto" ]; then
        BASEBOX_RAISE_WINDOW="0"
        if [ -n "${DISPLAY:-}" ] || [ -n "${WAYLAND_DISPLAY:-}" ]; then
            BASEBOX_RAISE_WINDOW="1"
        fi
    fi

    if [ "$BASEBOX_RAISE_WINDOW" != "1" ]; then
        return
    fi

    (
        BASEBOX_TRIES=0
        while [ "$BASEBOX_TRIES" -lt 25 ]; do
            BASEBOX_TRIES=$((BASEBOX_TRIES + 1))

            if command -v xdotool >/dev/null 2>&1; then
                BASEBOX_WIN_ID="$(xdotool search --onlyvisible --class dosbox-staging 2>/dev/null | tail -n 1 || true)"
                if [ -n "$BASEBOX_WIN_ID" ]; then
                    xdotool windowactivate "$BASEBOX_WIN_ID" >/dev/null 2>&1 || true
                    xdotool windowraise "$BASEBOX_WIN_ID" >/dev/null 2>&1 || true
                    exit 0
                fi
            fi

            if command -v wmctrl >/dev/null 2>&1; then
                if wmctrl -a "DOSBox" >/dev/null 2>&1; then
                    exit 0
                fi
                if wmctrl -x -a org.dosbox-staging.dosbox-staging.org.dosbox-staging.dosbox-staging >/dev/null 2>&1; then
                    exit 0
                fi
            fi

            sleep 0.2
        done
    ) >/dev/null 2>&1 &
}

launch_basebox_background() {
    BASEBOX_LAUNCH_MODE="$1"
    shift

    case "$BASEBOX_LAUNCH_MODE" in
        nohup+setsid)
            nohup setsid "$BASEBOX_EXEC" "$@" </dev/null >> "$LOG_FILE" 2>&1 &
            ;;
        nohup)
            nohup "$BASEBOX_EXEC" "$@" </dev/null >> "$LOG_FILE" 2>&1 &
            ;;
        setsid)
            setsid "$BASEBOX_EXEC" "$@" </dev/null >> "$LOG_FILE" 2>&1 &
            ;;
        *)
            "$BASEBOX_EXEC" "$@" </dev/null >> "$LOG_FILE" 2>&1 &
            ;;
    esac

    log_line "launch: $BASEBOX_LAUNCH_MODE pid=$!"
}

start_basebox_detached() {
    GEOS_SYSTEM_ROOT="$ENSEMBLE_DIR"
    GEOS_VIDEO="soft"
    export GEOS_SYSTEM_ROOT GEOS_VIDEO

    if [ "${ENSEMBLE_DESKTOP:-}" = "1" ]; then
        # desktop.sh: no program, GEOS takes its default launcher and last state
        set -- ui.dll
    else
        set -- ui.dll 'SYSTEM\SYSAPPL\MANAGER.GEO' 'SYSTEM\SYSAPPL\FIRSTRUN.GEO'
    fi

    if command -v systemd-run >/dev/null 2>&1; then
        BASEBOX_SYSTEMD_UNIT="ensemble-basebox-$$-$(date +%s)"
        if systemd-run --user --quiet --collect --unit "$BASEBOX_SYSTEMD_UNIT" \
            --working-directory="$ENSEMBLE_DIR" \
            --property=KillMode=process \
            --property="StandardOutput=append:$LOG_FILE" \
            --property="StandardError=append:$LOG_FILE" \
            --setenv=DISPLAY="${DISPLAY:-}" \
            --setenv=WAYLAND_DISPLAY="${WAYLAND_DISPLAY:-}" \
            --setenv=XDG_RUNTIME_DIR="${XDG_RUNTIME_DIR:-}" \
            --setenv=XDG_SESSION_TYPE="${XDG_SESSION_TYPE:-}" \
            --setenv=GEOS_SYSTEM_ROOT="$GEOS_SYSTEM_ROOT" \
            --setenv=GEOS_VIDEO="$GEOS_VIDEO" \
            --setenv=GEOS_HOST="${GEOS_HOST:-}" \
            -- "$BASEBOX_EXEC" "$@"; then
            log_line "launch: systemd-run unit=$BASEBOX_SYSTEMD_UNIT"
            return 0
        fi
        log_line "launch: systemd-run failed, using nohup/setsid fallback"
    fi

    if command -v nohup >/dev/null 2>&1; then
        if command -v setsid >/dev/null 2>&1; then
            launch_basebox_background "nohup+setsid" "$@"
        else
            launch_basebox_background "nohup" "$@"
        fi
    elif command -v setsid >/dev/null 2>&1; then
        launch_basebox_background "setsid" "$@"
    else
        launch_basebox_background "background" "$@"
    fi

    return 0
}

# The console without a window environment: GEOS needs X there.  xinit starts an
# X server with GEOS as its only client, in the single window of desktop.sh over
# the whole screen, and ends the server when GEOS exits.
needs_console_x() {
    [ "$(uname -s)" = "Linux" ] && [ -z "${DISPLAY:-}" ] && [ -z "${WAYLAND_DISPLAY:-}" ]
}

print_x_install_hint() {
    X_PACKAGE_MANAGER="unknown"
    if command -v detect_package_manager >/dev/null 2>&1; then
        X_PACKAGE_MANAGER="$(detect_package_manager)"
    fi

    case "$X_PACKAGE_MANAGER" in
        apt)
            printf '  sudo apt install xserver-xorg xinit xauth x11-xserver-utils\n'
            ;;
        dnf)
            printf '  sudo dnf install xorg-x11-server-Xorg xorg-x11-drv-libinput xorg-x11-xinit xorg-x11-xauth xrandr\n'
            ;;
        pacman)
            printf '  sudo pacman -S xorg-server xorg-xinit xorg-xauth xorg-xrandr\n'
            ;;
        zypper)
            printf '  sudo zypper install xorg-x11-server xf86-input-libinput xinit xauth xrandr\n'
            ;;
        *)
            printf '  Install the X.Org server, xinit, xauth and xrandr with the package manager of your system.\n'
            ;;
    esac
}

check_console_x() {
    X_SERVER="$(command -v X 2>/dev/null || command -v Xorg 2>/dev/null || true)"
    if [ -n "$X_SERVER" ] && command -v xinit >/dev/null 2>&1; then
        return 0
    fi

    log_line "x11: error: no window environment, and xinit or the X server is not installed"
    {
        printf 'Error: Ensemble needs a window environment, and none is running here.\n'
        printf 'It can start on the console by itself if the X server and xinit are installed:\n\n'
        print_x_install_hint
        printf '\nThen start Ensemble again.\n'
    } >&2
    exit 1
}

start_on_console_x() {
    X_DISPLAY="0"
    while [ -e "/tmp/.X${X_DISPLAY}-lock" ] || [ -e "/tmp/.X11-unix/X${X_DISPLAY}" ]; do
        X_DISPLAY=$((X_DISPLAY + 1))
    done

    set -- "$X_SERVER" ":$X_DISPLAY" -nolisten tcp

    # the console of the user: another one would not belong to the login
    X_TTY="$(tty 2>/dev/null || true)"
    case "$X_TTY" in
        /dev/tty[0-9]*) set -- "$@" "vt${X_TTY#/dev/tty}" -keeptty ;;
    esac

    # only programs of this user may use the display
    X_AUTH_FILE=""
    if command -v xauth >/dev/null 2>&1 && command -v mcookie >/dev/null 2>&1 &&
        X_AUTH_FILE="$(mktemp 2>/dev/null)"; then
        if XAUTHORITY="$X_AUTH_FILE" xauth -q add ":$X_DISPLAY" . "$(mcookie)" >> "$LOG_FILE" 2>&1; then
            XAUTHORITY="$X_AUTH_FILE"
            export XAUTHORITY
            set -- "$@" -auth "$X_AUTH_FILE"
        else
            log_line "x11: warning: no access control, xauth failed"
        fi
    fi

    ENSEMBLE_X_CLIENT="1"
    export ENSEMBLE_X_CLIENT
    log_line "launch: xinit $*"
    X_STATUS="0"
    xinit "$SCRIPT_DIR/ensemble-run.sh" -- "$@" >> "$LOG_FILE" 2>&1 || X_STATUS="$?"
    [ -z "$X_AUTH_FILE" ] || rm -f "$X_AUTH_FILE"

    log_line "launcher: xinit ended with status $X_STATUS"
    if [ "$X_STATUS" -ne 0 ]; then
        printf 'Error: The X server for Ensemble failed (status %s). See %s\n' "$X_STATUS" "$LOG_FILE" >&2
        exit 1
    fi
    if ! grep -q '^x11: GEOS ended with status 0$' "$LOG_FILE"; then
        printf 'Error: Ensemble ended unexpectedly. See %s\n' "$LOG_FILE" >&2
        exit 1
    fi
}

# Prints the size of the X screen, <width>x<height>; nothing if unknown.
console_x_size() {
    X_SIZE=""
    if command -v xrandr >/dev/null 2>&1; then
        X_SIZE="$(xrandr --current 2>/dev/null |
            sed -n 's/^Screen .* current \([0-9]*\) x \([0-9]*\),.*/\1x\2/p' | head -n 1)"
    fi
    if [ -z "$X_SIZE" ] && command -v xdpyinfo >/dev/null 2>&1; then
        X_SIZE="$(xdpyinfo 2>/dev/null |
            sed -n 's/^ *dimensions: *\([0-9]*x[0-9]*\) pixels.*/\1/p' | head -n 1)"
    fi
    if [ -z "$X_SIZE" ] && [ -r /sys/class/graphics/fb0/virtual_size ]; then
        X_SIZE="$(tr ',' 'x' < /sys/class/graphics/fb0/virtual_size)"
    fi
    printf '%s\n' "$X_SIZE"
}

# The client of xinit: X ends with it, so it waits for GEOS (which stays the same
# process when it restarts itself).  xinit does not tell how its client ended, the
# log does.
run_x_client() {
    unset ENSEMBLE_X_CLIENT
    GEOS_SYSTEM_ROOT="$ENSEMBLE_DIR"
    GEOS_VIDEO="soft"
    GEOS_HOST="single"
    # GEOS_SCREEN counts GEOS pixels, GEOS_SCALE screen pixels for each
    GEOS_SCALE="${GEOS_SCALE:-1}"
    export GEOS_SYSTEM_ROOT GEOS_VIDEO GEOS_HOST GEOS_SCALE

    # No window manager could maximize the window: it starts in the full size.
    if [ -z "${GEOS_SCREEN:-}" ]; then
        GEOS_SCREEN="$(console_x_size | awk -F x -v scale="$GEOS_SCALE" \
            '$1 > 0 && $2 > 0 { if (scale < 1) scale = 1; printf "%dx%d\n", $1 / scale, $2 / scale }')"
        if [ -n "$GEOS_SCREEN" ]; then
            export GEOS_SCREEN
        else
            unset GEOS_SCREEN
            log_line "x11: warning: unknown screen size (no xrandr), not full screen"
        fi
    fi

    log_line "launch: $BASEBOX_EXEC on display ${DISPLAY:-}, screen ${GEOS_SCREEN:-default}"
    GEOS_STATUS="0"
    "$BASEBOX_EXEC" ui.dll || GEOS_STATUS="$?"
    log_line "x11: GEOS ended with status $GEOS_STATUS"
    exit "$GEOS_STATUS"
}

resolve_basebox_binary() {
    OS_NAME="$(uname -s)"
    ARCH_NAME="$(uname -m)"

    # A 32-bit system can run with a 64-bit kernel, which reports x86_64 or
    # aarch64 (Raspberry Pi OS 32 bit on a Pi 4).
    case "$OS_NAME:$ARCH_NAME" in
        Linux:x86_64|Linux:amd64)
            if [ "$(getconf LONG_BIT 2>/dev/null || true)" = "32" ]; then
                ARCH_NAME="i686"
            fi
            ;;
        Linux:aarch64|Linux:arm64)
            if [ "$(getconf LONG_BIT 2>/dev/null || true)" = "32" ]; then
                ARCH_NAME="armv8l"
            fi
            ;;
    esac

    case "$OS_NAME:$ARCH_NAME" in
        Darwin:*)
            BASEBOX_BIN_REL="binmac/geosrun"
            ;;
        Linux:x86_64|Linux:amd64)
            BASEBOX_BIN_REL="binl64/geosrun"
            ;;
        Linux:i[3-6]86)
            BASEBOX_BIN_REL="binl/geosrun"
            ;;
        Linux:aarch64|Linux:arm64)
            BASEBOX_BIN_REL="binrpi64/geosrun"
            ;;
        Linux:armv[678]*)
            # one build for ARMv6, from the Raspberry Pi 1 on
            BASEBOX_BIN_REL="binrpi/geosrun"
            ;;
        Linux:*)
            printf 'Error: Unsupported Linux architecture: %s\n' "$ARCH_NAME" >&2
            ;;
        *)
            printf 'Error: Unsupported platform for ensemble.sh: %s\n' "$OS_NAME" >&2
            ;;
    esac

    if [ -z "${BASEBOX_BIN_REL:-}" ]; then
        exit 1
    fi

    BASEBOX_EXEC="${ENSEMBLE_DIR}/BASEBOX/${BASEBOX_BUILD}/${BASEBOX_BIN_REL}"
}

# The GEOS setup.  NCORE has no DOS that could run SETUP.BAT, so this does what
# GSETUP (FREEGEOS/<version>/GSETUP.BAT and GSETUP.EXE) does by default:
#   - no GEOS.INI/GEOSEC.INI: "install" (the user's folders and files,
#     GINST.BAT), then "activate"
#   - update.txt, or no GFS.INI: "activate" only (GACT.BAT, GFS.INI)
#   - else nothing
# All of it runs in the Ensemble folder, with relative names.
setup_fail() {
    log_line "setup: error: $1"
    printf 'Error: GEOS setup: %s\n' "$1" >&2
    exit 1
}

setup_say() {
    log_line "setup: $1"
    printf '%s\n' "$1"
}

# The name on disk of $2 in the directory $1, whatever its case; $2 if missing.
setup_name() {
    SETUP_FOUND="$(ls -A "$1" 2>/dev/null | grep -i -x -F -e "$2" | head -n 1 || true)"
    printf '%s\n' "${SETUP_FOUND:-$2}"
}

setup_has_file() {
    [ -f "./$(setup_name . "$1")" ]
}

# Move setup.tmp over the file $1: it is there complete or not at all.
setup_replace() {
    mv -f ./setup.tmp "./$(setup_name . "$1")" || setup_fail "cannot write $1"
}

setup_copy_file() {
    cp "$1" ./setup.tmp && chmod u+w ./setup.tmp || setup_fail "cannot copy $1"
    setup_replace "${1##*/}"
}

# GINST.BAT: the user's folders and files.  GEOS.INI comes last, as the sign
# that all is there.
setup_install() {
    SETUP_FROM="$SETUP_DIST_DIR/SETUP/INSTALL"
    [ -f "$SETUP_FROM/GEOS.INI" ] || [ -f "$SETUP_FROM/GEOSEC.INI" ] ||
        setup_fail "no GEOS.INI in $SETUP_FROM"

    setup_say "Installing GEOS $SETUP_VERSION ..."
    for SETUP_ITEM in "$SETUP_FROM"/*; do
        case "${SETUP_ITEM##*/}" in
            GEOS.INI|GEOSEC.INI) ;;
            *) cp -R "$SETUP_ITEM" . || setup_fail "cannot copy $SETUP_ITEM" ;;
        esac
    done
    for SETUP_ITEM in "$SETUP_FROM/GEOS.INI" "$SETUP_FROM/GEOSEC.INI"; do
        [ ! -f "$SETUP_ITEM" ] || setup_copy_file "$SETUP_ITEM"
    done
}

# GSETUP.EXE /WRITEGFS: GFS.INI names the image and the INI file of the version.
setup_write_gfs_ini() {
    # NET.INI, or NETEC.INI in an error checking version
    SETUP_NET_INI="$(tr -d '\r' < "$SETUP_DIST_DIR/GACT.BAT" |
        sed -n 's/.*\/WRITEGFS  *\([A-Za-z.]*\).*/\1/p' | head -n 1)"
    SETUP_FROM="$SETUP_DIST_DIR/BOOT"

    [ -n "$SETUP_NET_INI" ] || setup_fail "no /WRITEGFS in $SETUP_DIST_DIR/GACT.BAT"
    [ -f "$SETUP_FROM/GFS.IMG" ] || setup_fail "missing $SETUP_FROM/GFS.IMG"
    [ -f "$SETUP_FROM/$SETUP_NET_INI" ] || setup_fail "missing $SETUP_FROM/$SETUP_NET_INI"

    # Read-only as a hint to the user, as GSETUP has it.
    chmod a-w "$SETUP_FROM/$SETUP_NET_INI" 2>/dev/null ||
        log_line "setup: warning: cannot set $SETUP_NET_INI read-only"

    SETUP_BOOT="FREEGEOS\\$SETUP_VERSION\\BOOT"
    printf '%s\r\n' \
        '; Do not change this file by hand.' \
        '; An update will overwrite changes.' \
        '' \
        '[system]' \
        'fs = MEGAFILE.GEO' \
        '' \
        '[paths]' \
        "top = $SETUP_BOOT GFS:\\FG" \
        "ini = $SETUP_BOOT\\$SETUP_NET_INI" \
        '' \
        '[gfs]' \
        "file = $SETUP_BOOT\\GFS.IMG" \
        'drive = GFS' \
        "bootstrapPath = $SETUP_BOOT" \
        'cacheFile = none' > ./setup.tmp || setup_fail "cannot write GFS.INI"
    chmod a-w ./setup.tmp 2>/dev/null ||
        log_line "setup: warning: cannot set GFS.INI read-only"
    setup_replace GFS.INI
}

# GACT.BAT: the files of the version in the main folder, then GFS.INI.
setup_activate() {
    setup_say "Activating GEOS $SETUP_VERSION ..."
    for SETUP_ITEM in "$SETUP_DIST_DIR/SETUP/ACTIVATE"/*; do
        [ ! -f "$SETUP_ITEM" ] || setup_copy_file "$SETUP_ITEM"
    done
    setup_write_gfs_ini
}

run_geos_setup() {
    SETUP_BAT="$(setup_name . SETUP.BAT)"
    SETUP_VERSION=""
    if [ -f "$SETUP_BAT" ]; then
        # "call freegeos\bld1743\gsetup": the version to use
        SETUP_VERSION="$(tr -d '\r' < "$SETUP_BAT" | tr 'a-z' 'A-Z' |
            sed -n 's/^ *CALL  *FREEGEOS\\\([^\\ ]*\)\\GSETUP.*/\1/p' | head -n 1)"
    fi
    if [ -z "$SETUP_VERSION" ]; then
        log_line "setup: skipped, no version in $SETUP_BAT"
        return 0
    fi

    if ! setup_has_file GEOS.INI && ! setup_has_file GEOSEC.INI; then
        SETUP_MODE="install"
    elif [ -f ./update.txt ]; then
        SETUP_MODE="update"
    elif ! setup_has_file GFS.INI; then
        SETUP_MODE="activate"
    else
        log_line "setup: nothing to do"
        return 0
    fi

    SETUP_DIST_DIR="$(setup_name . FREEGEOS)"
    SETUP_VERSION="$(setup_name "$SETUP_DIST_DIR" "$SETUP_VERSION")"
    SETUP_DIST_DIR="$SETUP_DIST_DIR/$SETUP_VERSION"
    log_line "setup: $SETUP_MODE, version $SETUP_VERSION"
    [ -f "$SETUP_DIST_DIR/GACT.BAT" ] || setup_fail "missing $SETUP_DIST_DIR/GACT.BAT"
    [ -d "$SETUP_DIST_DIR/SETUP/ACTIVATE" ] || setup_fail "missing $SETUP_DIST_DIR/SETUP/ACTIVATE"

    if [ "$SETUP_MODE" = "install" ]; then
        setup_install
    fi
    setup_activate
    rm -f ./update.txt || setup_fail "cannot delete update.txt"
    setup_say "GEOS setup complete."
}

main() {
    resolve_basebox_binary
    cd "$ENSEMBLE_DIR"

    if [ "${ENSEMBLE_X_CLIENT:-}" = "1" ]; then
        run_x_client
    fi

    write_start_log "$@"
    log_line "basebox: $BASEBOX_EXEC"
    load_linux_deps_helper

    if [ ! -f "$BASE_CONFIG_FILE" ]; then
        log_line "error: missing static config $BASE_CONFIG_FILE"
        printf 'Error: Missing static config at %s\n' "$BASE_CONFIG_FILE" >&2
        exit 1
    fi

    generate_runtime_config

    if [ ! -x "$BASEBOX_EXEC" ]; then
        log_line "error: missing executable $BASEBOX_EXEC"
        printf 'Error: Expected Basebox executable not found at %s\n' "$BASEBOX_EXEC" >&2
        exit 1
    fi

    run_linux_runtime_deps_check

    if needs_console_x; then
        check_console_x
        run_geos_setup
        start_on_console_x
        exit 0
    fi

    run_geos_setup

    start_basebox_detached "$@"
    log_line "launch: request submitted"
    focus_basebox_window
    log_line "launcher: exiting"
    exit 0
}

main "$@"
