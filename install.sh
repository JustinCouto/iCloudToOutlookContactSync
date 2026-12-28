#!/bin/bash
# Installs iCloudToOutlookContactSync for the current user and opens its setup window.
#
#   Straight from GitHub:        curl -fsSL https://raw.githubusercontent.com/JustinCouto/iCloudToOutlookContactSync/main/install.sh | bash
#   From a copy of the project:  ./install.sh   (builds the app first; needs Xcode)
#
# Everything is inside main, so a download that is cut off half way runs nothing.
set -euo pipefail

main() {
  local zip_url="${CONTACTSYNC_ZIP_URL:-https://github.com/JustinCouto/iCloudToOutlookContactSync/releases/latest/download/iCloudToOutlookContactSync.zip}"
  local label="app.iCloudToOutlookContactSync"
  local app="$HOME/Applications/iCloudToOutlookContactSync.app"

  fail() { echo; echo "ERROR: $*" >&2; exit 1; }

  [ "$(uname)" = "Darwin" ] || fail "iCloudToOutlookContactSync only runs on a Mac."
  [ "$(sw_vers -productVersion | cut -d. -f1)" -ge 13 ] || fail "iCloudToOutlookContactSync needs macOS 13 or newer."

  local work new_app here=""
  work="$(mktemp -d)"
  trap 'rm -rf "'"$work"'"' EXIT

  # Build from the project only when this script was run as a file inside it,
  # never when it was piped in from the internet.
  if [ -n "${BASH_SOURCE[0]:-}" ] && [ -f "${BASH_SOURCE[0]}" ]; then
    here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
  fi
  if [ -n "$here" ] && [ -f "$here/Package.swift" ] && [ -x "$here/scripts/build-app.sh" ]; then
    echo "Building iCloudToOutlookContactSync (this takes a minute)..."
    "$here/scripts/build-app.sh" >"$work/build.log" 2>&1 || { tail -20 "$work/build.log"; fail "The build failed."; }
    new_app="$here/dist/iCloudToOutlookContactSync.app"
  else
    echo "Downloading iCloudToOutlookContactSync..."
    curl -fsSL "$zip_url" -o "$work/app.zip" || fail "Could not download iCloudToOutlookContactSync. Check your internet connection and try again."
    ditto -x -k "$work/app.zip" "$work" || fail "The download was damaged. Try again."
    new_app="$work/iCloudToOutlookContactSync.app"
  fi
  [ -x "$new_app/Contents/MacOS/iCloudToOutlookContactSync" ] || fail "The app was not found in the download."

  # Stop the daily job (if this is an update) while the app is replaced.
  launchctl bootout "gui/$(id -u)/$label" 2>/dev/null || true
  # Close a setup window left open from an earlier run.
  pkill -x iCloudToOutlookContactSync 2>/dev/null || true
  sleep 1

  mkdir -p "$HOME/Applications"
  rm -rf "$app"
  ditto "$new_app" "$app"
  xattr -dr com.apple.quarantine "$app" 2>/dev/null || true

  # On an update the daily job is switched back on straight away, so it keeps
  # running even if the setup window is closed without clicking anything.
  local plist="$HOME/Library/LaunchAgents/$label.plist"
  if [ -f "$plist" ]; then
    launchctl bootstrap "gui/$(id -u)" "$plist" 2>/dev/null || true
  fi

  echo "Opening the setup window. Choose your Outlook.com account there and click the blue button."
  open "$app"
}

main "$@"
