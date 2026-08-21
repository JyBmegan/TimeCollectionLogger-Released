# AppleClient

This directory is the self-contained iPhone, iPad, Apple Watch, widgets, and
Mac bridge client. The existing Python daemon and `WidgetApp/` remain
independent macOS components.

## Layout

| Directory | Responsibility |
|---|---|
| `SharedCore/` | Models, local storage, deferred CloudKit storage, timeline merging, colours, widget cache |
| `iOSApp/` | iPhone and iPad timelines, manual recording, notifications, and Watch connectivity |
| `WatchApp/`, `WatchWidgets/` | Watch recording controls and complication/Smart Stack widget |
| `Widgets/` | iPhone/iPad home screen widgets |
| `MacBridge/` | Private CloudKit to local Python/Notion bridge; never holds a Notion secret |
| `Config/` | Entitlements and target metadata |

## Free personal build

1. Install the free Xcode app from the Mac App Store and sign in with the Apple
   ID that owns your Personal Team. This does not need to be the iPad's iCloud
   Drive Apple Account.
2. Open `TimeCollectionMobile.xcodeproj` in this directory.
3. In Xcode, select the same Personal Team for the iPhone, widget, and Watch
   targets. Do not add iCloud or Family Controls capabilities.
4. Select an iPhone or iPad and run `TimeCollectioniOS`. The same target is
   universal; simply select the iPad as the run destination when deploying to
   iPad.

The free build records time on each device: start/stop a timer, add past time,
use the home-screen widget as a quick route into recording, or use the Watch
controls through the paired iPhone. Local reminders are also available. Personal
development signing expires periodically, so deploy again from Xcode when iOS
asks for a refreshed signature.

## Free iCloud Drive sync

The free build can still sync iPhone and iPad records to this Mac and then to
Notion. It uses a user-selected iCloud Drive folder, so it needs neither a paid
CloudKit entitlement nor a separate network app. The Notion key stays in the
Mac Keychain and never goes to an iPhone, iPad, or Watch.

### On the Mac

The bridge is a small local helper that reads iCloud Drive files and gives them
to the existing `aw_sync.py` Notion process. Start it once:

```bash
bash icloud_sync.sh install
```

It creates and watches this folder:

```text
iCloud Drive/TimeLogger/MobileSync
```

It runs automatically after login. These commands are useful later:

```bash
bash icloud_sync.sh status
bash icloud_sync.sh restart
bash icloud_sync.sh stop
```

### On the iPhone and iPad

1. Open **Time Collection** -> **Settings** -> **Sync**.
2. Tap **Choose TimeLogger folder**. In Files, choose **iCloud Drive** and then
   the folder named **TimeLogger**. Do not choose its `MobileSync` subfolder.
3. Install the same app on the iPad through Xcode and repeat step 2. Shortcuts
   automations must still be created once on each device because Apple stores
   them per device.

### When the iPad uses a different Apple Account

The iPad can use a different iCloud Drive account. On the Mac, open Finder,
select `iCloud Drive/TimeLogger`, choose **Share**, invite the iPad's Apple
Account, and give it **Can make changes** permission. Accept the invitation on
the iPad. Then, in Time Collection on the iPad, choose that shared folder in
**Settings** -> **Sync**. The folder may appear under **Shared** in Files rather
than at the top of iCloud Drive. Select the `TimeLogger` folder itself, never
its `MobileSync` child folder.

The Mac owns the bridge and continues to watch the shared folder. The iPad only
gets access to the sync files in that folder; it never receives the Notion key.

Every completed record is kept locally first. A record tries to send after it is
created, when the app becomes active, or when **Sync now** is tapped. The app
writes UUID-named files to iCloud Drive; the Mac imports them every 30 seconds.
If the Mac is asleep, iCloud is slow, or Notion is temporarily unavailable, the
record remains queued and will retry later. `aw_sync.py` continues to own the
Notion write and acknowledges each UUID exactly once.

### Apple Watch

The Watch does not need iCloud Drive access or a separate Notion connection. Its
start, stop, and quick-add actions are delivered to the paired iPhone with
WatchConnectivity. The iPhone exports them through the same iCloud folder. Run
the `TimeCollectioniOS` target on the paired iPhone to embed the Watch app; if
watch installation needs a retry, select `TimeCollectionWatch` as the Xcode run
destination once.

## Capability limits

Apple does not allow a free Personal Team to provision either `iCloud: CloudKit`
or `Family Controls`. Therefore the free build cannot use iCloud's automatic
device sync and cannot monitor selected app or website usage. The iCloud Drive
bridge uses the Files picker, where the user explicitly grants access to the
shared `TimeLogger` folder; it is separate from an app-owned CloudKit container.
The desktop ActivityWatch collector continues to work independently.

The original CloudKit, Screen Time, and Mac-to-Notion bridge implementation is
retained for an Apple Developer Program configuration. Enable those capabilities
only after joining that paid program and regenerating the project with the paid
configuration.

## Free app-aware automation

The free build includes Shortcuts actions named **Start Tracked App Timer** and
**Stop Tracked App Timer**. They make a local record without opening the app or
displaying the activity name. Configure them separately for each app you choose
to track:

1. Open **Shortcuts** on the iPhone, choose **Automation**, then create a new
   personal automation with the **App** trigger.
2. Select one app, choose **Is Opened**, turn off **Ask Before Running**, then
   add Time Collection's **Start Tracked App Timer** action. Use a stable tracking
   key such as `wechat`, plus its Category and Project. The Project field is
   the entry name used throughout the app and Notion.
3. Create a second automation for the same app with **Is Closed**. Add Time
   Collection's **Stop Tracked App Timer** action and give it exactly the same
   tracking key, such as `wechat`.
4. Repeat for the few apps that matter, and repeat the setup on the iPad because
   personal automations are device-specific.

This is an approximate app-level timer, not access to the system Screen Time
database. Starting another tracked app also ends the prior tracked timer, which
prevents overlapping records when iOS delays a close event. A force quit,
system interruption, or missing close event can still leave the final timer
running too long. It also cannot distinguish individual websites within Safari.

## Privacy and Screen Time

- The free build stores only user-created logs on the current device. It does
  not store a Notion key on the iPhone, iPad, or Watch.
- In the paid configuration, Screen Time remains optional. Its selected-app
  tokens are local to the device and are never sent to Notion.
- Quiet reminders are scheduled at 09:00, 11:00, ..., 23:00. They have no
  sound or activity name. In iOS Settings, set Time Collection to Notification
  Center only and disable previews to avoid banners during meetings.

## Mac bridge contract

The free iCloud Drive bridge and paid CloudKit configuration use these files
under `~/.timecollectionlogger/`:

- `mobile_inbox.json`: pending mobile entries, written atomically by the Mac bridge.
- `mobile_sync_ack.json`: Notion page confirmations, written atomically by `aw_sync.py`.
- `widget_data.json`: current Notion week export, read by the bridge and mirrored to CloudKit.

The free bridge additionally uses these user-visible iCloud Drive files:

- `TimeLogger/MobileSync/outbox/<UUID>.json`: one completed mobile record.
- `TimeLogger/MobileSync/acknowledgements.json`: Mac confirmations that let a device clear its outbox file.
- `TimeLogger/MobileSync/snapshots/<Monday>.json`: Notion timeline cache for iPhone and iPad.

The UUID acknowledgement prevents a bridge restart from creating a duplicate
Notion page. A mobile entry remains visible on the devices until its matching
Notion snapshot contains the acknowledged page ID.
