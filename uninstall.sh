#!/bin/bash
# Removes iCloudToOutlookContactSync from this Mac. Contacts already copied to Outlook stay there.
set -uo pipefail

main() {
  local label="app.iCloudToOutlookContactSync"

  launchctl bootout "gui/$(id -u)/$label" 2>/dev/null
  pkill -x iCloudToOutlookContactSync 2>/dev/null
  rm -f "$HOME/Library/LaunchAgents/$label.plist"
  rm -rf "$HOME/Applications/iCloudToOutlookContactSync.app"
  rm -f "$HOME/Library/Logs/iCloudToOutlookContactSync.log" "$HOME/Library/Logs/iCloudToOutlookContactSync.launchd.log"
  tccutil reset AddressBook "$label" >/dev/null 2>&1

  echo "iCloudToOutlookContactSync was removed. The daily sync has stopped."
  echo "Contacts it copied to Outlook are still there."
  echo "Your settings and do-not-sync list were kept in:"
  echo "  $HOME/Library/Application Support/iCloudToOutlookContactSync"
  echo "Delete that folder too if you do not plan to install again."
}

main "$@"
