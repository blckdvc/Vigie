# Vigie

**Know a drive is dying before it takes your data with it.** Vigie reads the SMART health data of every drive on your Mac and tells you, in one glance, which ones are fine and which ones need attention. On a Mac with 12 drives and a RAID volume it reads everything in 0.2 second, sits at 0.1 % CPU or less between readings, and the whole app weighs 3 MB.

Vigie is a native Apple Silicon take on drive-health utilities such as DriveDx, kept deliberately small: no kernel extension, no helper tool, no administrator password. It talks to the drives through the SMART interfaces macOS already ships. *Vigie* is the French word for the lookout posted at the top of a ship's mast.

- **One glance is enough** — every drive gets a verdict (Good, Needs attention, Failing) and a health percentage, in the window and in the menu bar.
- **Nothing to install besides the app** — NVMe and SATA drives are read through macOS's own IOKit interfaces, without root.
- **It tells you what changed** — a log records every counter that got worse (reallocated sectors, pending sectors, media errors…), even if it happened while Vigie was closed.
- **It warns you** — a notification and, if you want, an e-mail as soon as a drive degrades, and the dot on the menu bar icon turns orange or red.
- **RAID volumes too** — SoftRAID volumes, their member drives and their I/O errors, read from the driver built into macOS: SoftRAID itself does not have to be installed.
- **Every attribute, readable** — the full SMART table with values, worst values, thresholds and decoded raw data, in English or French.
- **Drives that stay awake while you work** — optionally keeps the drives you choose from spinning down as long as you are at the keyboard, so the Finder never waits for a sleeping disk.
- **Light at rest** — one reading every 30 minutes by default, no background activity in between, about 30 MB of memory when started in the menu bar.

![Vigie — a hard drive that needs attention, with its indicators and SMART attributes](docs/screenshot-main.png)

### Support the project

Free and open-source 🙂 — if you feel like it, buy me a few tokens:

[![Buy me tokens](docs/buy-me-tokens.png)](https://paypal.me/lbenh)

**Contents:** [Drive health](#drive-health) · [Partitions and volumes](#partitions-and-volumes) · [Volumes view](#volumes-view) · [RAID volumes](#raid-volumes) · [SMART attributes](#smart-attributes) · [Log and notifications](#log-and-notifications) · [Keeping drives awake](#keeping-drives-awake) · [Menu bar](#menu-bar) · [Zoom](#zoom) · [Settings](#settings) · [Keyboard shortcuts](#keyboard-shortcuts) · [macOS integration](#macos-integration) · [Installation](#installation) · [Building](#building) · [Releasing](#releasing) · [Known limits](#known-limits) · [Project layout](#project-layout)

## Drive health

- The **Drives** section of the sidebar lists every physical drive: model, capacity, temperature, first mounted volume and a status badge. Disk images are not listed.
- The header shows the verdict, then capacity, type (SSD or hard drive with its rotation rate), interface, device name, serial number, firmware and the volumes that live on the drive, including volumes of a software RAID it is a member of.
- Tiles summarise what matters: health, remaining life (SSDs), temperature, power-on time, power cycles, total data written.
- **Failing** means the drive itself reports an imminent failure, or a pre-failure attribute has reached the manufacturer's threshold, or an NVMe critical warning is raised.
- **Needs attention** means a counter that should stay at zero is not (reallocated, pending or uncorrectable sectors, spin retries, end-to-end errors, NVMe media errors), an SSD has used 90 % of its rated life, or the drive runs hot (50 °C for hard drives, 70 °C for SSDs).
- The reasons are spelled out in a banner above the table.

![Vigie — an SSD whose wear indicator has reached the manufacturer's threshold](docs/screenshot-failing.png)

NVMe drives show their health log instead of ATA attributes:

![Vigie — an NVMe SSD in good health, with its health log](docs/screenshot-nvme.png)

A drive that does not hand its SMART data to macOS is still listed, with an explanation:

![Vigie — a USB drive whose SMART data is unavailable](docs/screenshot-unavailable.png)

When no drive is found, the window says so:

![Vigie — the empty state, no drive detected](docs/screenshot-empty.png)

## Partitions and volumes

- Click the chevron in front of a drive to unfold what it holds: its partitions, the APFS volumes inside each container with their role (System, Data, Preboot…), and any RAID volume built on it.
- Each line gives the device name, the kind and the size; mounted volumes stand out from the rest.
- Unfolded drives are remembered.

![Vigie — two drives unfolded, showing their partitions and volumes](docs/screenshot-tree.png)

## Volumes view

- The switch at the top of the sidebar turns the list around: **Drives** lists the drives and what they hold, **Volumes** lists the mounted volumes first, each followed by the physical drives it lives on (⌘1 and ⌘2 from the View menu).
- The sidebar can be widened or narrowed by dragging its right edge, so that long names are no longer cut; the width is kept between launches, and a double-click on the edge puts back the default width.
- Each volume shows its format, its size, its free space and the worst verdict of its drives: a RAID volume or an APFS container spread over several drives (Fusion Drive) lists every drive behind it, so a volume at risk is seen at once.
- Drives that hold no mounted volume are listed after the volumes, so none goes missing.
- Clicking a drive opens it; clicking a RAID volume opens the volume. The choice is remembered.

![Vigie — the volumes view, each volume followed by the drives behind it](docs/screenshot-volumes.png)

## RAID volumes

- SoftRAID volumes appear in their own section above the drives: RAID level, capacity and number of member drives. Click the chevron to unfold the logical volumes the array holds.
- The detail shows the state of the volume, free space, I/O errors and each member drive with its own SMART verdict; clicking a member opens it.
- Vigie reads all of this from the SoftRAID driver that ships with macOS, through the I/O Registry: the SoftRAID application is not needed, and neither are administrator rights.
- Without SoftRAID, a volume is reported as degraded when a member drive seen at an earlier reading is no longer part of it.
- **Optional, when SoftRAID is installed** (a switch in the settings, on by default): Vigie asks SoftRAID's `softraidtool` for what the driver does not publish — the exact state of the volume (rebuilding, out of sync…), the date of its last validation, its creation date, optimization and safeguard settings, the I/O and error counters SoftRAID keeps for each member drive, and SoftRAID's own log in a third tab. Only the tool's reading commands are used; a reading then takes two to three seconds instead of a fraction of a second.
- A volume that leaves its normal state, or whose I/O error count grows, is logged, notified and reflected by the menu bar dot, like a drive.
- Creating, validating, rebuilding or repairing a volume is still done from SoftRAID.

![Vigie — a SoftRAID mirror in its normal state, unfolded, with its member drives](docs/screenshot-raid.png)

![Vigie — the log of a RAID volume that has become degraded](docs/screenshot-raid-degraded.png)

![Vigie — SoftRAID's own log for a degraded volume](docs/screenshot-raid-softraid.png)

## SMART attributes

- SATA drives: identifier, name, normalised value, worst value, threshold and raw data for each attribute. Raw data is decoded where its meaning is known (hours, temperature, bytes written and read).
- NVMe drives: the 17 fields of the SMART / Health Information log (spare capacity, life used, data units, unsafe shutdowns, media errors, time spent above the warning and critical temperatures…).
- Every column is sortable, and column widths are remembered.
- **Copy Report** in the toolbar puts a plain-text report of the selected drive on the clipboard.

## Log and notifications

- At each reading Vigie compares every drive with what it last saw of it, and records what got worse: a status change, or an increase of a watched counter.
- The comparison also covers what happened while the app was not running: the reference state is kept on disk.
- A notification is posted for anything at "Needs attention" level or worse; the **Test** button of the settings posts one to check that they come through.
- **E-mail alerts**, optional: give an SMTP server, a sender and one or several recipients in the settings, and Vigie sends one e-mail per reading for the same events. SSL/TLS, STARTTLS or no encryption; the password is kept in the keychain, and **Send a test e-mail** checks the whole chain. Gmail and iCloud need an app-specific password.
- The e-mail is sent with the `curl` that ships with macOS; the password reaches it on its standard input, never on its command line.
- The sidebar footer shows the number of drives, the number of logged events, the size of the log on disk (a single JSON file, a few kilobytes) and how long the last reading took.

![Vigie — the log of a hard drive whose reallocated sectors keep growing](docs/screenshot-log.png)

![Vigie — the settings of e-mail alerts](docs/screenshot-alerts.png)

## Keeping drives awake

Some hard drives, NAS models above all, park themselves after a few idle minutes on their own; the next access then waits several seconds for them to spin up, and the Finder or a download freezes meanwhile.

- Turn on **Keep chosen drives from sleeping while I use the Mac** in the settings and tick the drives concerned; nothing is ticked at first. Vigie then reads a small hidden file, `.vigie-keepawake`, on each volume of those drives, every 30 seconds to 5 minutes (one minute by default), straight from the disk with the cache bypassed.
- A RAID volume is ticked as a whole: its file is 32 MB, so that each reading reaches every member drive. On a single drive the file is 1 MB.
- It only happens while you are there: after 10 minutes without keyboard or mouse activity Vigie stops, and the drives go to sleep as usual.
- Only drives with a mounted volume are offered, and never the startup volume. Unticking a drive, or turning the option off, deletes its file.
- macOS has its own timer too: if *Put hard disks to sleep when possible* is on in System Settings → Energy, turn it off (or run `sudo pmset -a disksleep 0`).

## Menu bar

- Vigie stays in the menu bar when its window is closed. The icon is the app's glyph with a small dot that sums up the state of all the drives: green when every drive is fine, orange when one needs attention, red when one is failing.
- The menu lists each drive with its status and temperature (choosing one opens it in the window), then Open Vigie, Refresh Now, Settings, About, Check for Updates and Quit.

## Zoom

The whole interface scales from 70 % to 200 % in 10 % steps: text, icons, row heights, column widths and panel widths. The factor is remembered.

![Vigie — the interface zoomed to 130 %](docs/screenshot-zoom.png)

## Settings

- Reading interval: every 5, 15 or 30 minutes, every hour, every 6 hours, or on demand only. Drives are also read again when a volume is mounted or unmounted and when the Mac wakes.
- Notifications on or off, with a test button.
- E-mail alerts: server, encryption, port, user name, password, sender, recipients.
- Keep chosen drives from sleeping while the Mac is in use: which drives, and how often to read from them.
- Hide the Dock icon: Vigie then lives in the menu bar only, and leaves the app switcher (⌘⇥) and the menus at the top of the screen.
- Start in the menu bar, without opening the window (macOS 15 and later): the app then uses about 30 MB instead of 50 until the window is first opened.
- Complete RAID volumes with SoftRAID, when it is installed.
- Open Vigie at login.
- Clear the log.

![Vigie — the settings window](docs/screenshot-settings.png)

## Keyboard shortcuts

| Shortcut | Action |
| --- | --- |
| ⌘R | Read every drive now |
| ⌘1 | List the drives first |
| ⌘2 | List the volumes first, with the drives behind each |
| ⌘+ | Zoom in |
| ⌘- | Zoom out |
| ⌘0 | Actual size |
| ⌘, | Settings |
| ⌘Q | Quit |

## macOS integration

- Interface in English or French, following the system language.
- Window size and position, column widths, zoom and selected drive are restored at launch.
- Automatic updates through Sparkle (**Check for Updates…** in the app menu and in the menu bar menu).
- A custom About window, opened from the app menu or by clicking the logo in the toolbar.

![Vigie — the About window](docs/screenshot-about.png)

## Installation

1. Download `Vigie-<version>.zip` from the [latest release](https://github.com/blckdvc/Vigie/releases/latest) and move `Vigie.app` to `/Applications`.
2. The app is signed but not notarised. On first launch macOS refuses to open it: open **System Settings → Privacy & Security**, scroll down and click **Open Anyway**. Or remove the quarantine flag: `xattr -dr com.apple.quarantine /Applications/Vigie.app`.
3. Allow notifications when asked, if you want to be warned when a drive degrades.

Vigie needs no other permission: no Full Disk Access, no administrator password. It requires an Apple Silicon Mac and macOS 14 or later.

## Building

```bash
./build.sh
open build/Vigie.app
```

- Requires the Xcode command line tools. `build.sh` compiles for arm64 with Swift Package Manager, assembles `build/Vigie.app`, embeds Sparkle (thinned to arm64) and signs everything.
- The signing identity is read from the `IDENTITE` environment variable, else from the first line of a local `.identite` file (ignored by git), else the app gets an ad hoc signature.
- Demonstration mode, with invented drives and nothing read from or written to the machine: `build/Vigie.app/Contents/MacOS/Vigie -demoData YES` (add `-selectedDrive demo3`, `-sidebarMode volumes`, `-detailTab journal` or `softraid`, `-expandedDrives demo1,demo3`, `-demoStage empty` or `degraded`, `-showAbout YES`, `-showSettings YES` or `-zoom 1.3` to choose what is shown).
- `tools/screenshots.sh` retakes every screenshot of this page from the demonstration mode; `tools/make-icon.sh` redraws the icon.

## Releasing

```bash
./release.sh 0.2.0
```

Sets the version, builds, zips the app, signs the archive with the Sparkle key from the keychain, generates `appcast.xml`, tags, pushes and creates the GitHub Release. Installed copies then find the update by themselves.

## Known limits

- **USB enclosures are mostly out of reach.** macOS does not pass SMART commands through USB mass storage, and Vigie installs no driver to work around it. Internal drives, Thunderbolt enclosures and NVMe drives work; a few USB bridges that macOS itself exposes as SMART-capable work too.
- **The health percentage is a heuristic**, not a manufacturer figure: it combines the margin left on life-critical attributes with a penalty for bad sectors. Trust the verdict and the reasons more than the number.
- Vendor-specific attributes are shown with a generic name, and some raw values are packed in vendor formats that are displayed as plain numbers.
- Reading SMART data may wake a hard drive that had spun down. Lengthen the reading interval if that matters to you.
- RAID support is limited to SoftRAID volumes; Apple RAID sets are not shown as such, and no validation or rebuild can be started from Vigie. Without SoftRAID installed, the state of a volume is deduced from its member drives and the driver's error counters: a rebuild in progress or an out-of-sync mirror is not told apart from a normal volume.
- No self-tests (short or extended) can be started from the app yet.
- Apple Silicon only.
- Memory footprint is about 50 MB once the window has been opened, about 30 MB when the app was started in the menu bar and the window never opened: that is the cost of SwiftUI, not of the readings. Closing the window gives back very little of it; only a restart in the menu bar does.
- Keeping a drive awake needs a mounted, writable volume on it; on a volume Vigie cannot write to (a Time Machine disk, for instance) ticking the drive has no effect.

## Project layout

| Path | Role |
| --- | --- |
| `Sources/CSMART/` | C module: opens IOKit's NVMe and ATA SMART plug-in interfaces and returns the raw pages |
| `Sources/Vigie/SmartReader.swift` | Finds physical drives, partitions and RAID volumes in the I/O Registry, reads and parses the drives in parallel |
| `Sources/Vigie/HealthRules.swift` | Attribute names, verdict, health percentage, reasons |
| `Sources/Vigie/Volumes.swift` | Mounted volumes paired with the drives they live on, for the volumes view |
| `Sources/Vigie/Raid.swift` | SoftRAID volumes: state, optional details from `softraidtool`, views |
| `Sources/Vigie/KeepAwake.swift` | Periodic uncached reads that keep hard drives from spinning down |
| `Sources/Vigie/Mailer.swift` | E-mail alerts through SMTP, password in the keychain |
| `Sources/Vigie/Store.swift` | Periodic reading, log, notifications, text report, Sparkle |
| `Sources/Vigie/ContentView.swift` | Main window: sidebar, header, tiles, log |
| `Sources/Vigie/AttributeTable.swift` | Sortable attribute table with remembered column widths |
| `Sources/Vigie/VigieApp.swift` | Scenes, menus, menu bar item, settings, About window |
| `Sources/Vigie/DemoData.swift` | Invented drives and events of the demonstration mode |
| `Resources/` | `Info.plist`, icon, images, English and French strings |
| `tools/` | Icon drawing, screenshot script |
| `build.sh`, `release.sh` | Assembling and signing the app, publishing a version |
