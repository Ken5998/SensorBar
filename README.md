# SensorBar

A lightweight, native macOS client for [PRTG Network Monitor](https://www.paessler.com/prtg).
See your alarms and warnings at a glance in the menu bar, get notified when a sensor goes down,
and browse, pause, acknowledge and discover devices in a full window without opening the web
interface.

SensorBar is written in Swift and SwiftUI, has no third-party dependencies and talks only to your
PRTG servers through PRTG's documented HTTP API.

## Features

- **Menu bar status:** red badge with the number of down sensors, yellow badge for warnings
  (unusual sensors optional). A plain icon when everything is fine.
- **Alarm panel:** Down, Down (Partial), Warning, Unusual and acknowledged sensors, grouped by server,
  sorted by severity and priority, with filter and search.
- **Actions:** acknowledge an alarm (with message and duration), pause for a while or indefinitely,
  scan now, open the sensor in the PRTG web interface, copy name or link.
- **Main window** (click the window icon in the panel, or open SensorBar again from Finder):
  - *Alarms:* every sensor that needs attention in a sortable table; acknowledge, pause, resume
    or scan several sensors at once.
  - *Devices and Sensors:* the probe, group and device tree with sensor counts, all sensors of a
    device with their last value, search across devices and sensors. Like the PRTG web interface,
    the tree loads one level at a time (a group's content when you expand it, a device's sensors
    when you open it) and the search runs on the server, so it stays fast with tens of thousands
    of sensors. Pause, resume, scan and run auto-discovery on devices and groups, and add devices.
  - *Log:* recent PRTG log entries (state changes, acknowledgements, pauses), filterable by period
    and text.
- **Notifications:** new alarms, optionally new warnings and cleared alarms, with a minimum
  priority. Clicking a notification opens the sensor in PRTG.
- **Multiple servers**, each with its own credentials.
- **Secure by default:** API keys and passhashes are kept in the macOS Keychain. A password, if you
  use one, is exchanged once for the passhash and never stored. Self-signed certificates are only
  accepted for servers where you allow it.
- Launch at login, configurable refresh interval, English and Italian.

Requires macOS 14 Sonoma or later, on Apple silicon or Intel.

## Install

1. Download the latest `SensorBar-x.y.z.dmg` from [Releases](https://github.com/Ken5998/SensorBar/releases),
   open it and drag **SensorBar** to **Applications**.
2. SensorBar is not notarized yet, so macOS blocks the first launch. Open
   **System Settings › Privacy & Security** and click **Open Anyway**, or run:

   ```sh
   xattr -dr com.apple.quarantine /Applications/SensorBar.app
   ```

3. On first launch the settings window opens: add your PRTG server.

After an update macOS may ask once whether SensorBar can read its Keychain item. Choose
**Always Allow**.

## Connecting to PRTG

You need the address of your PRTG web server (for example `https://prtg.example.com`) and one of:

| Method | Where to find it |
| --- | --- |
| **API key** (recommended) | PRTG › Setup › Account Settings › API Keys. Choose *Acknowledge access* or higher if you want to acknowledge alarms from SensorBar; *Read access* is enough for monitoring only. |
| **Username + passhash** | PRTG › Setup › Account Settings › My Account. Also what PRTG Hosted Monitor uses. |
| **Username + password** | SensorBar fetches the passhash once and stores only that. |

Use **Test Connection** in the settings to check access before saving. If your server uses a
self-signed certificate, enable **Accept self-signed certificates** for that server.

For scripted setups you can also add a server from the command line; the key is stored in the
Keychain like from the settings window:

```sh
open -a SensorBar --args --add-server https://prtg.example.com --api-key YOUR_KEY --name "PRTG"
```

SensorBar uses the classic PRTG HTTP API (`/api/table.json`, `/api/getstatus.htm`,
`/api/acknowledgealarm.htm`, …), which is available on every PRTG server. PRTG API v2 does not
need to be enabled.

Pausing, scanning, auto-discovery and adding devices need an API key with write access
(*Full access*) or a user account that may change objects.

### Adding devices

PRTG's HTTP API creates devices by cloning an existing one (`/api/duplicateobject.htm`): pick a
device to copy settings and sensors from, then give the new device its own name and address.
Clones start paused; SensorBar resumes them and can run auto-discovery right away. To add an
empty device with every option, use **Add in the Web Interface** in the same dialog.

## Build from source

With Xcode 16 or later (or the matching Command Line Tools):

```sh
swift test                  # unit tests for the PRTG client
swift run SensorBar         # run without an app bundle (no notifications)
./scripts/build-app.sh      # build dist/SensorBar.app, a zip and a dmg (universal)
```

You can also open `Package.swift` in Xcode.

The code is split in two targets:

- `PRTGKit`: the HTTP API client, response parsing, the device tree and alarm change tracking
  (Foundation only).
- `SensorBar`: the app (AppKit status item, SwiftUI panel, main window and settings).

## Releases

Releases are built by GitHub Actions. Bump `VERSION`, add `docs/releases/v<version>.md` with the
notes, and merge to `main`: once CI passes, the release workflow creates the tag and publishes the
dmg and zip that CI built and tested for that commit, with their SHA-256 checksums. It can also be
started by hand from the Actions tab (Release › Run workflow); it then reuses CI's build of the
commit, or builds on macOS when there is none.

## License

MIT. See [LICENSE](LICENSE).

SensorBar is an independent project and is not affiliated with or endorsed by Paessler.
PRTG is a trademark of Paessler.
