<p align="center">
  <img src="docs/brand.svg" width="420" alt="An iCloud cloud with an arrow arcing to an Outlook envelope">
</p>

<h1 align="center">iCloud to Outlook.com Email Contact Sync</h1>

<p align="center">
  Manage your contacts in iCloud. Have them ready in Outlook.<br>
  A free Mac app that copies your iCloud contacts to your Outlook account once a day, one way. Works with Outlook.com and Microsoft 365 email accounts.
</p>

<p align="center">
  <a href="https://github.com/JustinCouto/iCloudToOutlookContactSync/releases/latest/download/iCloudToOutlookContactSync.zip"><b>Download the installer</b></a>
  &nbsp;·&nbsp;
  <a href="https://justincouto.github.io/iCloudToOutlookContactSync/">How it works and how to install</a>
</p>

---

## Why

You use Outlook on your Mac for email, but you manage all your contacts in iCloud. Outlook does not see iCloud contacts unless you add your whole iCloud account to it. This app copies the first name, last name, email addresses and photo of your iCloud contacts into your Outlook account, so they come up when you write an email.

Everything happens on your Mac. There is no sign-up, no database and no server: the app copies contacts from the iCloud account to the Outlook account inside the Mac's own Contacts, and macOS sends them on to Microsoft.

## Before you install

1. **Sync your Mac's contacts with iCloud.** System Settings > your name > iCloud, click See All if you do not see Contacts, and turn on Contacts.
2. **Install the new Outlook for Mac** from the Mac App Store.
3. **Set up your email account in Outlook.** It can be an Outlook.com or Microsoft 365 email account, or any other account that your Mac can connect to as Microsoft Exchange in step 4.
4. **Connect that account to your Mac's contacts.** System Settings > Internet Accounts > Add Account > Microsoft Exchange, sign in with the same Outlook account, and turn on **Contacts**.

The installer checks for iCloud Contacts, Outlook and the connected account, and tells you what is missing.

## Install

**Download and open.** [Download the installer](https://github.com/JustinCouto/iCloudToOutlookContactSync/releases/latest/download/iCloudToOutlookContactSync.zip), unzip it if your browser did not, and double-click iCloudToOutlookContactSync. macOS will say it cannot verify the app, because the app is not signed with a paid Apple developer membership. Click **Done** (on older versions of macOS, **Cancel**; do not click Move to Trash). Then open System Settings > Privacy & Security, scroll to Security and click **Open Anyway**, and enter your Mac's administrator password if asked.

**Or paste one line in Terminal**, which skips that warning:

```
curl -fsSL https://raw.githubusercontent.com/JustinCouto/iCloudToOutlookContactSync/main/install.sh | bash
```

Either way a setup window opens. Click **Allow** when macOS asks about your contacts, choose the Outlook account, and click **Install and Sync Now**. The window shows what will be copied and asks before it starts. macOS then shows a "Background Items Added" notice: that is the daily sync being switched on.

<p align="center"><img src="docs/setup.png" width="560" alt="The setup window"></p>

To change the account or the do-not-sync list later, run the installer again, or open iCloudToOutlookContactSync from the Applications folder inside your home folder.

## How it behaves

- It is one way. iCloud is the original, Outlook is the copy. **Nothing in iCloud is ever changed.**
- Only contacts with an email address are copied. Outlook stores at most three email addresses per contact, so the first three are copied.
- A contact with a first name only is stored with that name in Outlook's last-name field. It looks the same in Outlook.
- A contact deleted from iCloud is removed from Outlook at the next sync.
- **Matching Outlook contacts are replaced.** If the Outlook account already has a contact whose email addresses all belong to one iCloud contact, it is replaced by the iCloud version. Its phone numbers, addresses, notes and photo in Outlook are lost. The setup window shows how many before you agree.
- A change in iCloud replaces the Outlook copy with a fresh one, so anything you add to a copied contact in Outlook is lost at that point. Do not edit copied contacts in Outlook.
- Outlook contacts that match no iCloud contact are never changed or deleted.
- The sync runs once a day a little after 9:00, and after login if that day's sync has not happened.
- If a scheduled sync would remove more than a quarter of the copied contacts (and more than 10), it stops instead. Open the app and click Save and Sync Now: it shows what will be removed and asks first.
- If syncs have been failing for 7 days, an alert appears with the reason. It cannot appear if the daily job has been switched off in System Settings > General > Login Items.

Each copied contact carries a web address starting with `contactsync://managed/`. That is how the app knows a contact is its own copy. Do not remove it, and do not merge a copied contact with another contact in Outlook: the merged contact would be treated as a copy.

If Outlook will not accept one particular contact, the rest are still synced and the log names the one left out.

## Do-not-sync list

In the setup window, click the link next to "Exclude certain email addresses or domains from syncing" and add one email address or domain at a time.

- Only a contact's email addresses are checked. The same text in a name, company or note does not matter.
- If any one of a contact's email addresses is on the list, the whole contact is left out.
- A domain also covers its subdomains. Upper and lower case do not matter.
- If you add an entry later, the matching contacts are removed from Outlook at the next sync.

The list is a text file at `~/Library/Application Support/iCloudToOutlookContactSync/do_not_sync.txt`.

## More than one Mac

You can install it on every Mac signed in to the same iCloud and Outlook accounts.

- Each Mac keeps its own do-not-sync list. Make them the same, or the Macs will add and remove the same contacts in turn.
- On a Mac where you have just added the Outlook account, wait until its contacts have finished appearing in the Contacts app before installing. Otherwise the app sees an empty account and copies everything again. The extra copies are removed at the following syncs.
- Keep every Mac on the same version of the app.
- All the Macs must use the same iCloud account. Two different iCloud accounts syncing to one Outlook account would undo each other.

## Uninstall

Open the app and click **Uninstall from this Mac**, or run:

```
curl -fsSL https://raw.githubusercontent.com/JustinCouto/iCloudToOutlookContactSync/main/uninstall.sh | bash
```

Contacts already copied to Outlook stay there.

## Commands

For the curious. The program inside the app also works from Terminal:

```
APP=~/Applications/iCloudToOutlookContactSync.app/Contents/MacOS/iCloudToOutlookContactSync
$APP status                     # last successful sync and any current problem
$APP sync --dry-run             # what a sync would change, without changing anything
$APP sync --dry-run --photos    # also the photo state of each contact
$APP sync                       # sync now
```

From Terminal, macOS asks whether Terminal may access your contacts. The log is at `~/Library/Logs/iCloudToOutlookContactSync.log`.

| What | Where |
| --- | --- |
| Chosen account, do-not-sync list, last-success time | `~/Library/Application Support/iCloudToOutlookContactSync/` |
| Which Outlook contacts are copies | A `contactsync://managed/` web address on each one |
| Daily schedule | `~/Library/LaunchAgents/app.iCloudToOutlookContactSync.plist` |

## For the maintainer

```
swift test                 # unit tests for the do-not-sync list and sync planning
./scripts/build-app.sh     # builds dist/iCloudToOutlookContactSync.app and .zip (needs Xcode)
./install.sh               # builds, installs on this Mac and opens the setup window
./scripts/make-icon.sh     # regenerates the app icon after changing docs/icon.svg
```

To publish a version: raise the version in `Resources/Info.plist`, run `./scripts/build-app.sh`, and attach `dist/iCloudToOutlookContactSync.zip` to a new GitHub release. The download links always point at the latest release. The web page is `docs/index.html`, served by GitHub Pages.

The app is ad-hoc signed (no Apple Developer membership). That is why macOS warns on first open, and why it asks again for Contacts access after an update.

---

An independent project, not affiliated with or endorsed by Apple or Microsoft. iCloud and Mac are trademarks of Apple Inc. Outlook and Outlook.com are trademarks of Microsoft Corporation. Provided as is, without warranty.
