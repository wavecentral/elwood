#!/bin/bash
# Copyright 2026 Mark A. Garcia
# SPDX-License-Identifier: ISC
#
# Elwood Clipboard Bridge — Diagnostic Collector
#
# Run this on your Mac to collect system info and logs for troubleshooting.
# Produces a diagnostics.tar.gz file in the current directory.
#

set -euo pipefail

# ---------------------------------------------------------------------------
# Data Collection Notice & Consent
# ---------------------------------------------------------------------------
# Use a pager if the notice is taller than the terminal, otherwise just cat it.
_show_notice() {
    cat <<'NOTICE'
========================================================================
  Elwood Clipboard Bridge — Diagnostic Data Collection
========================================================================

This script collects the following information to help troubleshoot
issues with the clipboard bridge:

  COLLECTED:
    - macOS version and CPU architecture
    - Machine hostname and local network name
    - iTerm2 version and Python API configuration
    - iTerm2 key binding configuration (script-related entries only)
    - Installed script file location, first 20 lines, and checksum
    - Dependency status (pngpaste, Homebrew, SSH client version)
    - Shell PATH environment variable
    - iTerm2 script-related log entries from the last hour
    - SSH config host names only (e.g., "Host myserver")

  NOT COLLECTED:
    - SSH private keys, passwords, or authentication credentials
    - SSH config details (ports, usernames, key paths, proxy settings)
    - Clipboard contents or any images
    - File contents outside of the bridge script itself
    - Browser history, cookies, or personal files
    - Any data from remote servers

  HOW THIS DATA IS USED:
    - The data is saved locally to a file named "diagnostics.tar.gz" in your
      current directory. Nothing is uploaded automatically.
    - You choose when and where to share the file (e.g., attaching
      it to a GitHub issue or sending it to a maintainer).
    - The file contains plain text only — you can decompress and inspect
      every file before sharing.

  DATA RETENTION:
    - The diagnostics.tar.gz file exists only on your machine until you delete it.
    - No data is transmitted, stored, or processed by any third party
      unless you explicitly share the file yourself.

========================================================================
NOTICE
}

NOTICE_LINES=40
TERM_LINES=$(tput lines 2>/dev/null || echo 24)

if [ "$NOTICE_LINES" -ge "$TERM_LINES" ]; then
    # Paginate: print one screenful at a time, pause between pages
    PAGE_SIZE=$((TERM_LINES - 2))
    _show_notice | {
        line_num=0
        while IFS= read -r line; do
            printf '%s\n' "$line"
            line_num=$((line_num + 1))
            if [ "$line_num" -ge "$PAGE_SIZE" ]; then
                printf '\033[7m-- Press any key to continue --\033[0m'
                read -rsn1 < /dev/tty
                printf '\r\033[K'
                line_num=0
            fi
        done
    }
else
    _show_notice
fi

printf "Do you agree to proceed with data collection? [y/N] "
read -r consent

case "$consent" in
    [yY]|[yY][eE][sS])
        echo
        echo "Collecting diagnostics..."
        ;;
    *)
        echo "Aborted. No data was collected."
        exit 0
        ;;
esac

DIAG_DIR=$(mktemp -d -t elwood-bridge-diag)
OUT_FILE="diagnostics.tar.gz"

# --- System info ---
{
    echo "=== Date ==="
    date
    echo
    echo "=== macOS Version ==="
    sw_vers
    echo
    echo "=== Architecture ==="
    uname -m
    echo
    echo "=== Hostname ==="
    hostname
    scutil --get LocalHostName 2>/dev/null || echo "(LocalHostName not set)"
    scutil --get ComputerName 2>/dev/null || echo "(ComputerName not set)"
} > "$DIAG_DIR/system_info.txt" 2>&1

# --- iTerm2 info ---
{
    echo "=== iTerm2 Version ==="
    if [ -d "/Applications/iTerm.app" ]; then
        defaults read /Applications/iTerm.app/Contents/Info.plist CFBundleShortVersionString 2>/dev/null || echo "unknown"
    else
        echo "iTerm2 not found at /Applications/iTerm.app"
    fi
    echo
    echo "=== Python API Enabled ==="
    defaults read com.googlecode.iterm2 EnableAPIServer 2>/dev/null || echo "not set (default: disabled)"
    echo
    echo "=== iTerm2 Python Runtime ==="
    ls -la ~/.config/iterm2/AppSupport/iterm2env/versions/ 2>/dev/null || \
    ls -la ~/Library/Application\ Support/iTerm2/iterm2env/versions/ 2>/dev/null || \
    echo "No Python runtime found"
} > "$DIAG_DIR/iterm2_info.txt" 2>&1

# --- Script installation ---
{
    echo "=== Script Locations ==="
    for dir in \
        ~/Library/Application\ Support/iTerm2/Scripts/AutoLaunch \
        ~/.config/iterm2/AppSupport/Scripts/AutoLaunch; do
        if [ -d "$dir" ]; then
            echo "Found: $dir"
            ls -la "$dir"/elwood_clipboard_bridge.py 2>/dev/null || echo "  script NOT found in $dir"
        fi
    done
    echo
    echo "=== Script Contents (first 20 lines) ==="
    for dir in \
        ~/Library/Application\ Support/iTerm2/Scripts/AutoLaunch \
        ~/.config/iterm2/AppSupport/Scripts/AutoLaunch; do
        if [ -f "$dir/elwood_clipboard_bridge.py" ]; then
            echo "--- $dir/elwood_clipboard_bridge.py ---"
            head -20 "$dir/elwood_clipboard_bridge.py"
            echo "..."
            echo
            echo "=== Script checksum ==="
            shasum -a 256 "$dir/elwood_clipboard_bridge.py"
        fi
    done
} > "$DIAG_DIR/script_install.txt" 2>&1

# --- Dependencies ---
{
    echo "=== pngpaste ==="
    which pngpaste 2>/dev/null || echo "pngpaste not in PATH"
    ls -la /opt/homebrew/bin/pngpaste 2>/dev/null || echo "/opt/homebrew/bin/pngpaste not found"
    ls -la /usr/local/bin/pngpaste 2>/dev/null || echo "/usr/local/bin/pngpaste not found"
    echo
    echo "=== pngpaste test ==="
    TMPIMG=$(mktemp /tmp/diag_clip_XXXX.png)
    if pngpaste "$TMPIMG" 2>/dev/null; then
        echo "pngpaste succeeded: $(wc -c < "$TMPIMG") bytes"
        rm -f "$TMPIMG"
    else
        echo "pngpaste failed or no image in clipboard (this is normal if no image is copied)"
        rm -f "$TMPIMG"
    fi
    echo
    echo "=== Homebrew ==="
    which brew 2>/dev/null || echo "brew not in PATH"
    echo
    echo "=== SSH ==="
    which ssh 2>/dev/null || echo "ssh not found"
    ssh -V 2>&1 || true
} > "$DIAG_DIR/dependencies.txt" 2>&1

# --- Key bindings ---
{
    echo "=== Global Key Bindings (looking for clipboard_bridge) ==="
    defaults read com.googlecode.iterm2 GlobalKeyMap 2>/dev/null | grep -A5 -i "clipboard_bridge" || echo "No global binding found for clipboard_bridge"
    echo
    echo "=== All Key Bindings mentioning 'invoke' or 'script' ==="
    defaults read com.googlecode.iterm2 GlobalKeyMap 2>/dev/null | grep -A5 -i -E "(invoke|script)" || echo "No invoke/script bindings found"
} > "$DIAG_DIR/key_bindings.txt" 2>&1

# --- SSH config (sanitized — host names only) ---
{
    echo "=== SSH Config Hosts (names only, no keys/passwords) ==="
    grep -i "^Host " ~/.ssh/config 2>/dev/null || echo "No ~/.ssh/config or no Host entries"
} > "$DIAG_DIR/ssh_hosts.txt" 2>&1

# --- Recent iTerm2 script logs ---
{
    echo "=== iTerm2 Script Log (last 200 lines from system log) ==="
    log show --predicate 'process == "iTerm2" AND eventMessage CONTAINS "script"' \
        --last 1h --style compact 2>/dev/null | tail -200 || echo "Could not read system log"
} > "$DIAG_DIR/iterm2_script_log.txt" 2>&1

# --- PATH in different contexts ---
{
    echo "=== Current shell PATH ==="
    echo "$PATH"
    echo
    echo "=== PATH from login shell ==="
    /bin/bash -l -c 'echo $PATH' 2>/dev/null || echo "failed"
    echo
    echo "=== PATH from zsh login ==="
    /bin/zsh -l -c 'echo $PATH' 2>/dev/null || echo "failed"
} > "$DIAG_DIR/path_info.txt" 2>&1

# --- Consent record ---
{
    echo "Data collection consent given: $(date -u '+%Y-%m-%dT%H:%M:%SZ')"
    echo "Script version: 1.0.0"
    echo "Collected by user: $(whoami)"
} > "$DIAG_DIR/consent_record.txt" 2>&1

# --- Bundle it ---
(cd "$DIAG_DIR" && tar cf - ./*.txt) | gzip -9 > "$OUT_FILE"
rm -rf "$DIAG_DIR"

echo
echo "Diagnostics saved to: $OUT_FILE"
echo
echo "Contents:"
tar tzf "$OUT_FILE"
echo
echo "You may inspect the contents before sharing:"
echo "  mkdir diagnostics_review && tar xzf $OUT_FILE -C diagnostics_review/"
echo
echo "Attach this file when reporting issues."
