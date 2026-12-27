<p align="center">
  <img src="readable/Assets.xcassets/AppIcon.appiconset/AppIcon.png" width="96" alt="readable app icon" />
</p>

<h1 align="center">readable</h1>

<p align="center">
  A minimalist native iOS EPUB reader built for sleep hygiene — pure OLED black, zero blue light, zero bloat.
</p>

---

## Why readable?

Reading in bed on a standard e-reader app exposes your eyes to bright whites, UI chrome, and short-wavelength blue-cyan light (~460–490 nm), which activates melanopsin receptors in the retina and suppresses melatonin production.

**readable** is designed around two goals:
1. **Minimize light emission** on OLED iPhones by keeping background pixels physically off (`#000000`) and rendering text strictly in deep red or warm amber wavelengths.
2. **Minimize visual and cognitive stimulation** — no social feeds, no streaks, no bright popups, no progress anxiety. Just your book in the dark.

## Design Principles

- **Zero bloat:** No onboarding, no login, no cloud sync, no analytics, no gamification, no decorative animations.
- **Two screens only:** A simple cover gallery (`Library`) and a full-screen paginated book view (`Reader`).
- **Zero external dependencies:** Built exclusively with native Apple frameworks (`SwiftUI`, `UIKit`, `CoreText`, `Compression`, `UniformTypeIdentifiers`, `Observation`).

## Features

- **Pure OLED Black (`#000000`)** across the entire app, including launch screen and dark system sheets.
- **Low-Stimulation Night Palettes**
  - **Deep Red (`#8B1A1A`)** — default on launch.
  - **Minimal Dark Red (`#5C0F0F`)** — ultra-dim red subpixels only.
  - **Warm Amber (`#B86B2B`)** — softer alternative with minimal blue output.
- **Dimmer Below iOS Minimum**
  - Automatically lowers screen brightness to `2%` when opening a book and restores your original brightness when returning to the library, backgrounding, or closing the app.
  - Additional black overlay dimmer (`0%` to `85%`) controlled from the reader menu to push luminance below the hardware brightness floor.
- **Progressive Sleep Timer**
  - Quick presets: `Off`, `15m`, `30m`, `45m`.
  - Gradually deepens the black overlay toward `85%` and smoothly shifts text color toward ultra-dark red (`#420808`) during the final minutes.
- **Distraction-Free Reading**
  - Full-screen CoreText pagination (`CTFramesetter`) with generous margins and serif typography.
  - Hidden status bar, hidden home indicator, and no visible page counter or percentage while reading.
  - Tap the left/right third of the screen to turn pages with a subtle fade; tap the center to toggle the minimal controls overlay (back to library, palette, dimmer, font size `14–30 pt`, sleep timer).
- **Minimal Cover Gallery & Local EPUB Support**
  - 2-column gallery displaying imported `.epub` books with automatically extracted covers (EPUB 3 `cover-image`, EPUB 2 `<meta name="cover">`, manifest heuristic, or first-page `<img>` fallback).
  - Covers are downscaled, cached locally under `Documents/Covers/`, and tinted to match your active night palette. Long-press a book to remove it.
  - Minimal fallback cover rendered with title and spine rule when an EPUB has no embedded cover image.
  - Automatic local persistence of reading position (chapter, page, character offset) and user preferences.

## Architecture

Everything runs locally with zero third-party packages:

| File | Responsibility |
| --- | --- |
| `Models.swift` | Sleep palettes, timer options, persisted book/position records, and EPUB content structures. |
| `ZIPArchive.swift` | Native ZIP reader (Stored + raw Deflate) powered by Apple's `Compression` framework. |
| `EPUBParser.swift` | Reads `META-INF/container.xml` → `.opf` → `spine`, extracts cover art, decodes HTML/Latin-1 entities, and preserves paragraphs, headings, bold, italic, and `<br>` breaks (with HTML fallback). |
| `PagePaginator.swift` | CoreText `CTFramesetter` pagination and zero-repagination color updates for smooth sleep-timer shifts. |
| `AppState.swift` | `@Observable` state, local library & cover caching, reading progress persistence, `BrightnessController`, and progressive sleep timer logic. |
| `LibraryView.swift` | 2-column OLED cover gallery, `fileImporter` for `.epub` files, and long-press deletion. |
| `ReaderView.swift` | Full-screen tap-paginated reader, dimmer overlay, and minimal center-tap controls. |
| `ContentView.swift` | Switches directly between `LibraryView` and `ReaderView`. |
| `readableApp.swift` | App entry point, dark color scheme enforcement, and `scenePhase` brightness handling. |

## Building & Running on iPhone

### Requirements
- Mac with **Xcode 26+** and the **iOS 26.1** platform component installed (*Xcode → Settings → Components*).
- An iPhone with OLED display (tested on **iPhone 16e**) and **Developer Mode** enabled.

### Steps
1. Clone the repository and open `readable.xcodeproj` in Xcode:
   ```bash
   git clone https://github.com/AlexandreTonin/readable-ios.git
   open readable-ios/readable.xcodeproj
   ```
2. Select the `readable` target → **Signing & Capabilities** → choose your Apple account under **Team** (leave *Automatically manage signing* enabled).
3. Connect your iPhone via USB, select it in Xcode's device picker, and press **⌘R**.
4. On first run with a free Personal Team, trust the developer profile on your iPhone under **Settings → General → VPN & Device Management**.

> **Tip — System-Wide Reduce White Point:** iOS does not expose a public API for *Reduce White Point*, so readable includes its own internal dimmer. If you also want iOS's system filter to turn on automatically (for notifications or Control Center), create a **Shortcuts → Automation → App** trigger: *When `readable` opens → Set White Point On* (and *Off* when closed).

## License

No license is currently specified. Feel free to explore and build it for personal use.
