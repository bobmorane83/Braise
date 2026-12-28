# Braise

**English** | [Français](README.fr.md)

Activity monitor for the Mac menu bar: processor, graphics, memory, data, bandwidth (download and upload),
Wi-Fi reception, storage, disk reads and writes, battery, temperature, fans and power. In English and French.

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
- **Right-click**: open Settings, quit.
- **Wi-Fi**: the Wi-Fi page lists the access points in range; click one to join it. macOS requires the Location Services
  permission for this (Braise does not read your location). Remembered passwords are stored in your keychain.
- **Data**: its page shows the data received and sent since the last reset, in total and by app, even across restarts.
- **Alert**: for percentage items, blinks the label and value in the bar when they go below or above a threshold; each item has its own direction and percentage, and the blinking speed is adjustable.
- **Order**: in Settings, drag the values in the purple preview.
- **Settings** (right-click or gear button): for each item, show it in the bar and in the panel, with its label, graph and value.
  “Icon” replaces the label text with an icon of your choice, “Stacked” puts the value below the label or icon,
  and “Tinted” colors the numbers by level, using the graph theme.
  For the whole app: refresh rate, graph width, density and colors,
  link quality dot (Wi-Fi signal or Internet), icon background color,
  spacing between items (below 16 points, they merge into a single icon), compact mode (one shared background
  and shorter texts, to save room in the menu bar), language
  (English, French or your Mac's language), hover bubble (top app in each chosen category, and current Wi-Fi access point), and open at login.
  If macOS hides the icons for lack of room, opening the app again goes straight to Settings.

## Install

macOS 13 or later, on an Apple Silicon Mac (M1 or later).

1. Download `Braise-1.5.dmg` from the [Releases](https://github.com/bobmorane83/Braise/releases) page, open it and drag Braise to Applications.
2. Open Braise. The app is not notarized by Apple, so macOS blocks it the first time.
   Go to System Settings → Privacy & Security and click “Open Anyway”.

## Build

Create the disk image: `./paquet.sh`. Build only: `./build.sh` (the Command Line Tools are enough), then open `build/Braise.app`.
Test (quit Braise first, or the menu bar runs out of room): `build/Braise.app/Contents/MacOS/Braise --selftest`

No measurement ever leaves your Mac. Only the “Link quality: Internet” option, off by default, sends a ping
to 1.1.1.1 (Cloudflare) every 5 seconds. Limitations: processor and memory details only cover the processes
of your own session (macOS reserves the others for administrators); the app is signed locally, not notarized.
Code comments and test output are in French.

## License

[MIT](LICENSE)
