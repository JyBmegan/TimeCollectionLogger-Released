# Time Collection

> Public source edition. Keep your personal deployment in a private fork: do not commit rules, activity history, runtime files, or credentials.

<p align="center">
  A private, personal timeline for the time you spend across Mac, iPhone, iPad, and Apple Watch.<br>
  <strong>Collect quietly. Review clearly. Keep the source of truth in Notion.</strong>
</p>

<p align="center">
  <img src="docs/images/timecollection-overview.svg" alt="Time Collection multi-device architecture and two-Mac sync" width="100%">
</p>

Time Collection combines local ActivityWatch collection on macOS, intentional
recording on iPhone/iPad/Apple Watch, a shared iCloud Drive folder, a Notion
timeline, and a desktop SwiftUI widget. It is built for personal use: no
tracking account, no Notion secret on mobile devices, and no public server.

| What it gives you | How it works |
| --- | --- |
| **A single timeline** | Mac and mobile records arrive in the same Notion database, then feed every timeline view. |
| **Useful data, not noise** | Adjacent records are merged and finished records shorter than three minutes are discarded. |
| **Private mobile capture** | Shortcuts, manual timers, and Watch actions never reveal activity names in reminders. |
| **Consistent visual language** | Category colours, privacy modes, daily/weekly timelines, and summaries are shared across devices. |

## Devices At A Glance

| Device | What it does | How it reaches Notion |
| --- | --- | --- |
| **Primary Mac** | ActivityWatch collection, desktop widget, mobile sync bridge | Owns the Keychain credentials and is the only mobile bridge owner. |
| **Second Mac** | Its own ActivityWatch collector and desktop widget | Writes its own Mac sessions to the same Notion database. |
| **iPhone / iPad** | Manual timer, past-time entry, Shortcuts automations, timeline and statistics | Writes UUID records to the shared `TimeLogger` iCloud Drive folder. |
| **Apple Watch** | Quick start/stop and quick-add controls | Sends actions to the paired iPhone, then follows the iPhone route. |

## Product Tour

### iPhone

<table>
  <tr>
    <td width="50%" align="center"><strong>Statistics</strong></td>
    <td width="50%" align="center"><strong>Timeline</strong></td>
  </tr>
  <tr>
    <td width="50%" align="center"><img src="docs/images/demo/iphone-statistics.png" alt="iPhone statistics dashboard" width="100%"></td>
    <td width="50%" align="center"><img src="docs/images/demo/iphone-two-day-timeline.png" alt="iPhone two-day timeline" width="100%"></td>
  </tr>
  <tr>
    <td width="50%" align="center"><strong>Record</strong></td>
    <td width="50%" align="center"><strong>Privacy and sync</strong></td>
  </tr>
  <tr>
    <td width="50%" align="center"><img src="docs/images/demo/iphone-record.png" alt="iPhone manual record screen" width="100%"></td>
    <td width="50%" align="center"><img src="docs/images/demo/iphone-settings.png" alt="iPhone privacy and sync settings" width="100%"></td>
  </tr>
</table>

### iPad

<table>
  <tr>
    <td width="50%" align="center"><strong>Week timeline</strong></td>
    <td width="50%" align="center"><strong>Visual summary</strong></td>
  </tr>
  <tr>
    <td width="50%" align="center"><img src="docs/images/demo/ipad-week.png" alt="iPad week timeline" width="100%"></td>
    <td width="50%" align="center"><img src="docs/images/demo/ipad-statistics.png" alt="iPad statistics dashboard" width="100%"></td>
  </tr>
</table>

## The Two Sync Paths

Code and personal data deliberately use different paths. This is what lets two
Macs use different Apple Accounts without giving GitHub your activity history
or credentials.

| Path | Purpose | What must never be put there |
| --- | --- | --- |
| **GitHub repository** | Source code, diagrams, templates, bug fixes | Notion keys, database IDs, activity history, personal `rules.json`, runtime files |
| **Shared iCloud Drive `TimeLogger` folder** | Your personal rules and iPhone/iPad/Watch bridge files | Source-of-truth secrets; it only carries encrypted iCloud Drive files and queued records |
| **Notion** | The canonical, editable timeline | API key |
| **macOS Keychain** | Notion API key and database ID, separately on each Mac that runs a collector | Nothing is synced automatically from Keychain |

## First Mac Setup

### 1. Install prerequisites

- [ActivityWatch](https://activitywatch.net/) and, for browser activity, the
  `aw-watcher-web` browser extension.
- [uv](https://docs.astral.sh/uv/) for the Python environment.
- A Notion integration and database with these exact properties:

| Property | Type |
| --- | --- |
| `App/Task` | Title |
| `Category` | Select |
| `Project` | Select |
| `Duration` | Number |
| `Time` | Date with time |

### 2. Clone and install

```bash
git clone git@github.com:JyBmegan/TimeCollectionLogger-Released.git ~/TimeCollectionLogger
cd ~/TimeCollectionLogger
uv sync
```

### 3. Keep secrets in macOS Keychain

```bash
security add-generic-password -a "$USER" -s "TimeCollectionLogger_NotionKey" -w "ntn_your_api_key"
security add-generic-password -a "$USER" -s "TimeCollectionLogger_NotionDB" -w "your_database_id"
```

### 4. Create the private iCloud Drive folder

The primary Mac owns this folder and the mobile bridge. Keep your real rules in
it, outside Git:

```bash
ICLOUD="$HOME/Library/Mobile Documents/com~apple~CloudDocs/TimeLogger"
mkdir -p "$ICLOUD"
mv rules.json "$ICLOUD/rules.json"
ln -s "$ICLOUD/rules.json" rules.json
bash icloud_sync.sh install
```

`bash icloud_sync.sh status` confirms that the bridge is active. Do **not**
install this bridge on the second Mac; otherwise both Macs could race to submit
the same phone record to Notion.

### 5. Build the desktop widget and start collection

```bash
cd ~/TimeCollectionLogger/WidgetApp
bash build.sh
open TimeWidget.app

cd ~/TimeCollectionLogger
mkdir -p logs
bash tcl.sh start
```

The widget refreshes from Notion. The daemon collects local Mac activity,
merges neighbouring compatible sessions, applies categories, and writes the
cleaned timeline to Notion.

## Add A Second Mac With A Different Apple Account

This is the exact setup for your other Mac. Its Apple Account can be different;
GitHub identity and iCloud Drive sharing are independent of that.

### 1. Keep personal deployments private

This published repository contains generic source code only. If you plan to
push personal changes, create a separate private repository for your own
deployment. Never push your real rules, activity history, runtime state, or
credentials to the public source repository. Use the same GitHub account on
both Macs, or invite the second GitHub account under **Settings ->
Collaborators**.

### 2. Share `TimeLogger` through iCloud Drive

On the primary Mac, open Finder -> **iCloud Drive** -> `TimeLogger` ->
**Share**. Invite the Apple Account used by the second Mac and choose **Can make
changes**. Accept the invitation on the second Mac. The folder may appear under
**Shared** rather than at the root of iCloud Drive.

### 3. Clone the private repository on the second Mac

```bash
git clone git@github.com:JyBmegan/TimeCollectionLogger-Released.git ~/TimeCollectionLogger
cd ~/TimeCollectionLogger
uv sync
```

### 4. Add the same Notion credentials to that Mac's Keychain

Keychain items do not travel between Macs. Add the same integration key and
database ID locally, using the two commands from the first-Mac setup above.
They remain in that Mac's Keychain, never in GitHub or iCloud Drive.

### 5. Link the accepted shared rules folder

In Finder, locate the shared `TimeLogger` folder and copy its actual path. Then
use that path here. This example is correct only when the accepted folder shows
at the root of iCloud Drive:

```bash
SHARED="$HOME/Library/Mobile Documents/com~apple~CloudDocs/TimeLogger"
rm -f ~/TimeCollectionLogger/rules.json
ln -s "$SHARED/rules.json" ~/TimeCollectionLogger/rules.json
```

### 6. Install ActivityWatch and the desktop pieces

Install ActivityWatch and its browser extension, build `WidgetApp`, then load
`com.timecollectionlogger.plist` using the commands from the first-Mac setup.
The second Mac now records its own desktop sessions and shares the same Notion
timeline. Leave `icloud_sync.sh` **off** on this Mac.

## iPhone, iPad, And Apple Watch

The Apple app is intentionally isolated in [`AppleClient/`](AppleClient/).
Its complete deployment, free-signing, iCloud Drive, Shortcuts, and Watch guide
is in [AppleClient/README.md](AppleClient/README.md).

The short version:

1. In Xcode, deploy `TimeCollectioniOS` to your iPhone or iPad. It is one
   universal target.
2. In the app, open **Settings -> Sync** and select the shared `TimeLogger`
   folder itself, not `MobileSync`.
3. Deploy the Watch companion through the paired iPhone. The Watch sends
   commands to the iPhone; it does not need the Notion key or iCloud folder.
4. On every device, configure only the Shortcuts automations you actually use.
   They provide approximate app-level timing, not access to iOS Screen Time.

## Daily Operation

| Task | Where to do it |
| --- | --- |
| Correct a published title, category, project, or time | Notion, then wait for the next export refresh |
| Add an app classification rule | `uv run aw_sync.py --set-rule "app" "Category" "Project"` |
| View or restart the Mac collector | `bash tcl.sh status`, `bash tcl.sh restart`, `bash tcl.sh logs` |
| Force a widget export | `uv run python3 widget_export.py` |
| Check the primary Mac's mobile bridge | `bash icloud_sync.sh status` |
| Refresh source code on either Mac | `git pull`, then rebuild `WidgetApp` and restart the daemon |

To remove a Notion entry, archive it and empty Notion's Trash, or use:

```bash
uv run aw_sync.py --delete-from-notion "keyword"
```

## Before Your First GitHub Push

This repository has been prepared so personal runtime data is ignored and a
safe [rules.example.json](rules.example.json) is provided instead of your real
rules. The following check must produce **no file names** for the three private
rules files:

```bash
git check-ignore -v rules.json rules_rebuilt.json WidgetApp/rules.json
git ls-files rules.json rules_rebuilt.json WidgetApp/rules.json
git diff --check
```

Review the staged change list before committing. In particular, never add
`rules.json`, `state.json`, `logs/`, `.env`, `~/.timecollectionlogger/`, or a
Keychain export. The repository should remain private even after this cleanup,
because old commits may contain personal configuration and Git history is
permanent until it is deliberately rewritten.

```bash
git status
git add -A
git diff --cached --stat
git diff --cached
```

Once that review looks right, create the commit and push it from the primary
Mac. Then the second Mac can pull the code independently of its Apple Account.

## Privacy Model

- **Mobile devices and Watch:** never receive the Notion key.
- **Macs:** each collector Mac stores its own Notion credentials in its local
  Keychain.
- **GitHub:** code and generic templates only; keep the repository private.
- **iCloud Drive:** personal sync folder, shared only with the devices and Macs
  you choose.
- **Notion:** the canonical timeline; category-only and hidden-name privacy
  modes are available in the app and desktop widget.
