# Braise

**English** | [Français](README.fr.md)

Activity monitor for the Mac menu bar: CPU, GPU, memory, data, bandwidth (download and upload),
Wi-Fi reception, storage, disk reads and writes, battery, temperature, fans, power and Time Machine backups. In English and French.

![Braise's panel open under the menu bar](docs/panel-en.png)

**Rest the pointer on the bar** to see which app is using the most resources.

![Hover bubble showing the top app in each category](docs/bubble-en.png)

**Five color themes**, or your own colors and background.

![The menu bar in five color themes](docs/themes-en.png)

<details>
<summary><b>See the settings</b>: choose exactly what appears, and where</summary>

![Braise settings window](docs/settings-en.png)

</details>

*Screenshots use sample data.* **[Download the latest version](https://github.com/bobmorane83/Braise/releases/latest)**

## Features

- **Click** an icon: a panel opens with the tiles you chose, the details of that item and the top apps.
- **Right-click**: open Settings, open Updates, quit.
- **Updates** (right-click → Updates…): shows the available version and its release notes. Choose to check manually, to be notified
  (one check a day, the default), or to have new versions installed automatically. Braise downloads the version from GitHub, checks it, replaces itself and reopens.
- **Wi-Fi**: the Wi-Fi page lists the access points in range; click one to join it. macOS requires the Location Services
  permission for this (Braise does not read your location). Remembered passwords are stored in your keychain.
- **Data**: its page shows the data received and sent since the last reset, in total and by app, even across restarts.
- **Alert**: blinks an item's label and value in the bar when it goes below or above a threshold, right away or after a delay; every item has its own threshold in its own unit, its own delay and speed (on for the chosen time, then off for 300 ms), and can also show a blinking dot in the panel.
- **Battery**: while charging, a green battery with a bolt replaces the label in the bar, and the alert stops.
- **Time Machine**: time since the latest backup, or progress while one is running. Its page shows the current step, the amount copied, the time remaining,
  and each backup disk: latest backup, plugged in or not, free space and number of backups. **Back Up Now** starts a backup from the panel. Its alert can warn you after a number of days without a backup.
- **Order**: in Settings, drag the values in the purple preview. With “Separate items”, ⌘-drag each item in the menu bar itself.
- **One setup per display** (Settings → General): Braise remembers the bar's content and layout for each display, and switches by itself when the main display changes. A new display starts from the current setup.
- **Only on the main display** (Settings → General): when macOS shows the menu bar on several displays, Braise stays blank on the others. macOS still reserves its space there.
- **Settings** (right-click or gear button): the list shows each item exactly as it looks in the bar; click one to open its page.
  Choose where it appears (bar, panel), its label as text or icon, its graph, its value next to or below the label,
  numbers colored by level, and its alert.
  The “General” page covers the whole app: refresh rate, graph colors, icon background color,
  spacing between items (below 16 points, they merge into a single icon), compact mode (one shared background
  and shorter texts, to save room in the menu bar), separate items (one icon per item, placed anywhere in the menu bar), language
  (English, French or your Mac's language), interface theme (automatic, dark or light; the menu bar always follows macOS), and open at login.
  The “Hover bubble” page chooses which items the bubble shows, in which order (drag a row), and how many apps for each, from 1 to 5. Items without apps
  show their value with a detail, such as free space, time left or the current Wi-Fi access point.
  If macOS hides the icons for lack of room, opening the app again goes straight to Settings.

## Install

macOS 13 or later, on an Apple Silicon or Intel Mac. The same download works on both. On Intel, some readings (temperature, power, GPU use by app) depend on the model.

1. Download `Braise-1.9.dmg` from the [Releases](https://github.com/bobmorane83/Braise/releases) page, open it and drag Braise to Applications.
2. Open Braise. The app is not notarized by Apple, so macOS blocks it the first time.
   Go to System Settings → Privacy & Security and click “Open Anyway”.

## Build

Create the disk image: `./paquet.sh`. Build only: `./build.sh` (the Command Line Tools are enough), then open `build/Braise.app`.
Test (quit Braise first, or the menu bar runs out of room): `./test.sh`

No measurement ever leaves your Mac. Once a day, unless you choose “Check manually”, Braise asks GitHub for the latest version number.
The “Link quality: Internet” option, off by default, sends a ping to 1.1.1.1 (Cloudflare) every 15 seconds, or 5 when in doubt. Limitations: CPU and memory details only cover the processes
of your own session (macOS reserves the others for administrators); the app is signed locally, not notarized.
Code comments and test output are in French.

## License

[MIT](LICENSE)
