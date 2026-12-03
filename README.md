<p align="center">
  <img src="assets/AppIcon.png" width="110" alt="SYSPULSE App Icon" />
</p>

<h1 align="center">SYSPULSE</h1>

<p align="center">
  <strong>A lightweight, native macOS Menu Bar system monitor &amp; maintenance suite built with Swift &amp; SwiftUI.</strong><br/>
  Inspired by <code>btop</code> and <code>Mole</code> — engineered natively for Apple Silicon (macOS 14+) with zero bloat.
</p>

<p align="center">
  <a href="https://github.com/rabbyedits-ai/SYSPULSE/releases/latest">
    <img src="https://img.shields.io/badge/Download-SYSPULSE--macOS.dmg-38BDF8?style=for-the-badge&logo=apple&logoColor=white" alt="Download DMG" />
  </a>
  <img src="https://img.shields.io/badge/macOS-14.0%2B-121722?style=for-the-badge&logo=macos&logoColor=white" alt="macOS 14+" />
  <img src="https://img.shields.io/badge/Apple%20Silicon-arm64-121722?style=for-the-badge" alt="Apple Silicon" />
  <a href="https://www.instagram.com/rabbyedits.ai/">
    <img src="https://img.shields.io/badge/Instagram-%40rabbyedits.ai-E1306C?style=for-the-badge&logo=instagram&logoColor=white" alt="@rabbyedits.ai" />
  </a>
</p>

---

## Features

### Real-Time Telemetry (`Monitor`)
- **Zero-Bloat Native APIs:** Collects live metrics directly via `Mach`, `sysctl`, `IOKit` (`AGXAccelerator`, `IOBlockStorageDriver`, `IOHIDEventSystemClient`), `vm_statistics64`, `NET_RT_IFLIST2` / `getifaddrs`, and `libproc` / `ps` — no terminal wrapper, minimal idle CPU & RAM footprint.
- **Customizable Menu Bar Strip:**
  - **7 Live Metrics:** `CPU Usage`, `GPU Usage`, `Memory`, `Network Speed`, `SoC Temperature`, `Disk I/O Speed`, and `Internal SSD Space`.
  - **8 Retina Widget Styles:** *Stacked Label*, *Stacked + Bars*, *Equalizer Bars* (with live per-core CPU bars), *Circular Ring*, *Pill Badge*, *Mini Line Graph*, *Icon + Text*, and *Compact Text*.
  - **5 Quick Presets:** *Stats Stacked*, *btop Telemetry*, *Minimal Rings*, *Equalizer Pro*, and *Pill Deck*, plus drag-and-drop reordering, color modes, spacing, dividers, and red alert thresholds.
- **btop-Inspired Frosted Glass Dashboard & Floating Window:**
  - **CPU & GPU Card:** Total/User/Sys CPU, Apple Silicon **Performance (`P`) & Efficiency (`E`) core** breakdown, `AGXAccelerator` GPU utilization & VRAM, load averages, uptime, live SoC temperature, and **Swift Charts** area/line history.
  - **Memory & Swap Card:** Segmented RAM bar (App, Wired, Compressed, Cached, Available), Swap usage, and native macOS memory pressure status.
  - **Storage & Disks Card:** Internal SSD and external volumes with live Read/Write Disk I/O chart.
  - **Network Card:** Active interface, local IPv4, live Download/Upload speed graph, peak & session totals.
  - **Process Manager:** Searchable, sortable process list with confirmation-protected **Terminate (`SIGTERM`)** and **Force Kill (`SIGKILL`)** actions.
  - **Always-on-Top Floating Mode:** Pop the dashboard out into a translucent floating window anytime.

### Maintenance & Optimization (`Clean & Optimize`)
- **Deep Clean:** Async Smart Scan with **Preview Files** inspection for User/App Caches, System Logs, Trash, Downloads older than 30 days, Developer caches, and **Media & Render Caches** (Adobe Premiere/After Effects Media & Peak caches while preserving LUTs/MOGRTs, DaVinci Resolve `CacheClip`, Xcode `DerivedData`).
- **Complete App Uninstaller:** Scans `/Applications` and `~/Applications`, matches `~/Library` leftovers across 12 locations (`Application Support`, `Preferences`, `Caches`, `Containers`, `Group Containers`, `Saved State`, etc.), and moves to Trash or permanently removes with confirmation.
- **System Optimize:** 4 instant password-free actions (**Flush DNS Cache**, **Refresh QuickLook & Fonts**, **Rebuild LaunchServices**, **Refresh Dock & Finder**) + **Quick Optimize (No Password)** batch button, **Free Inactive RAM** (`purge` + `mDNSResponder`), and an orphaned `~/Library/LaunchAgents` scanner.
- **Disk Usage Analyzer:** APFS-safe interactive storage explorer for Internal & External SSDs with **Swift Charts** bar breakdown, folder drill-down, **Reveal in Finder**, and **Move to Trash**.

### Deep Customization & Security (`⌘,`)
- **Built-in Themes:** *Obsidian Dark*, *Crimson Pulse*, *Cyber Neon*, and *macOS Native*, plus a custom accent color picker and glass opacity slider.
- **Startup & Privacy:** Native `SMAppService` **Launch at Login** toggle, Show/Hide Dock icon toggle, configurable refresh rate (`0.5s`, `1s`, `2s`, `5s`), `°C`/`°F` temperature unit, and **Touch ID for Admin Actions** (`LocalAuthentication`).

---

## Install on macOS

1. Download **`SYSPULSE-macOS.dmg`** from [**Releases**](https://github.com/rabbyedits-ai/SYSPULSE/releases/latest).
2. Open the DMG and drag **`SYSPULSE.app`** into your **`Applications`** folder.
3. **First Launch (Gatekeeper):** Since SYSPULSE is distributed independently outside the Mac App Store without paid Apple Developer ID notarization, macOS may show an unverified developer prompt the first time you open it:
   - Open **System Settings → Privacy & Security**, scroll down, and click **Open Anyway** next to **SYSPULSE** *(one-time only)*, or run:
     ```zsh
     xattr -cr /Applications/SYSPULSE.app
     ```

---

## Build from Source

Requirements: macOS 14.0+ (Apple Silicon) with Xcode or Apple Command Line Tools.

```zsh
git clone https://github.com/rabbyedits-ai/SYSPULSE.git
cd SYSPULSE
chmod +x build_app.sh
./build_app.sh
```

This generates the custom minimalist icon, compiles the release `arm64` binary with `-warnings-as-errors`, assembles `SYSPULSE.app`, and packages `SYSPULSE-macOS.dmg`.

---

## Project Structure

- `Package.swift` — Swift Package manifest (macOS 14+, Charts, IOKit, ServiceManagement, LocalAuthentication)
- `Sources/SYSPULSE/SYSPULSEApp.swift` — Menu Bar status item, popover state persistence, floating window, shortcuts
- `Sources/SYSPULSE/SystemMonitor.swift` — Native Mach / sysctl / IOKit / libproc telemetry collector
- `Sources/SYSPULSE/CleanerEngine.swift` — Deep Clean scanner, `LocalAuthentication` / admin privilege helper, System Optimize
- `Sources/SYSPULSE/AppUninstaller.swift` — Installed app & `~/Library` leftover scanner and uninstaller
- `Sources/SYSPULSE/DiskAnalyzer.swift` — APFS-safe disk usage tree analyzer for internal & external drives
- `Sources/SYSPULSE/Models.swift` — Telemetry & maintenance data models and Menu Bar style descriptors
- `Sources/SYSPULSE/ThemeManager.swift` — Themes, custom accents, Menu Bar presets, `SMAppService` & Touch ID settings
- `Sources/SYSPULSE/MenuBarView.swift` — Retina Menu Bar renderer (8 styles) & live Settings preview strip
- `Sources/SYSPULSE/DashboardView.swift` — Frosted glass popover & floating dashboard with Monitor / Clean switcher
- `Sources/SYSPULSE/MaintenanceView.swift` — Clean & Optimize UI (Deep Clean, Uninstaller, Optimize, Disk Usage)
- `Sources/SYSPULSE/SettingsView.swift` — 5-tab Settings window (`⌘,`)
- `scripts/generate_icon.swift` — Custom minimalist SYSPULSE `.icns` generator
- `build_app.sh` — Release build, `.app` bundler, and `.dmg` packager

---

## Creator & License

Built by **Rabby** — follow on Instagram [**@rabbyedits.ai**](https://www.instagram.com/rabbyedits.ai/) for more video editing tools & macOS workflows.

Released under the [MIT License](LICENSE).
