# Samsara Idle Overlay for Mac (Apple Silicon)

A menu bar app for Apple Silicon Macs (M1 and later) running macOS 13 Ventura or newer. It has two parts of the Windows app:

- **The overlay:** a floating "Truck activity" panel that stays on top on every desktop. It shows trucks idling past your threshold, trucks stopped outside a yard, and events that finished in the last few minutes. It opens on its own when trucks are active and hides when nothing is left. You can drag it anywhere and resize its width. It sets its own height.
- **Alerts:** a macOS notification when a vehicle passes the idle threshold, and when a truck has had its engine off outside a yard for longer than the stopped threshold. Each event alerts once, including after the app restarts. Click a notification to bring up the overlay.

History, comments, Google Sheets reports and automatic updates are Windows-only.

It uses the same rules as the Windows app (v1.1.1):

- It polls the Samsara vehicle stats feed (`engineStates`, `gps`) every 5 seconds.
- An idle row needs telemetry from the last 15 minutes.
- A stop only counts if it is more than 250 m from every Samsara address tagged as a **yard**, and outside any address you list as exempt. Stops longer than 4 hours are dropped.
- Locations use your Samsara address names, then Samsara's street address, then coordinates.
- Alerts only go out while the feed is current (a page within the last 2 minutes).

## Install

1. Download `SamsaraIdleOverlay-macOS-arm64.dmg` and drag **Samsara Idle Overlay** to Applications.
2. The app is not notarized by Apple, so the first launch is blocked. Open it once, then go to **System Settings → Privacy & Security** and click **Open Anyway**. Or run this in Terminal:

   ```bash
   xattr -dr com.apple.quarantine "/Applications/Samsara Idle Overlay.app"
   ```

3. Allow notifications when macOS asks. If you missed the prompt, turn them on in **System Settings → Notifications → Samsara Idle Overlay**.
4. Settings opens on first launch. Paste a Samsara API token with read access to vehicle statistics and addresses, then click **Save**. The token is kept in your login Keychain.

The truck icon in the menu bar shows `idling·stopped` counts. Its menu shows or hides the overlay and opens Settings.

## Settings

| Setting | Default |
| --- | --- |
| Idle threshold | 5 min |
| Stopped (engine off) threshold | 10 min |
| Keep finished events in the overlay | 2 min |
| Exempt addresses (besides yards) | Mechanic Shop LVR, TEC Equipment - Las Vegas |
| Idle alerts, stop alerts, alert sound | On |
| Show the overlay automatically | On |
| Appearance | Match macOS (Light or Dark available) |
| Open at login | Off |

## Building

Builds need a Mac with Xcode 15 or later:

```bash
cd mac
swift test
scripts/build-app.sh 1.0.0
```

The app, zip and dmg are written to `mac/dist/`. The **macOS app** GitHub workflow runs the same steps on an Apple Silicon runner and uploads the zip and dmg as a build artifact.
