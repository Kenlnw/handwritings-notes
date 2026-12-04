# InkSVG for iPadOS

Native Swift (SwiftUI + UIKit) handwriting & infinite-canvas mindmap app that stores every note as a standalone, portable `.svg` file inside a selectable local workspace folder.

## Features
- **True Native iPadOS App**: 120Hz/240Hz coalesced Apple Pencil input with streamline smoothing, OS-level `Pencil Only` palm rejection, Apple Pencil double-tap (Pen ↔ Eraser), and 2-finger pinch-to-zoom & pan.
- **Portable `.svg` Format**: Paper background, smooth Bezier strokes, explicit arrowheads (no `<marker>`), and native `<text>`/`<tspan>` (no `<foreignObject>`), viewable in iPad Files Quick Look, browsers, and desktop apps.
- **Selectable Local Workspace**: Browse folders directly in `Files → On My iPad → InkSVG` by default, or tap **Open Folder…** to pick any folder on your iPad or iCloud Drive (VS Code / Obsidian style).

## Build `.ipa` via GitHub Actions (No Mac Required)
1. Push this repository to GitHub (`main` branch).
2. Open the **Actions** tab → **Build iPad IPA** (runs automatically on push, or trigger manually).
3. Download the `InkSVG-iPad-IPA` artifact (`InkSVG.ipa`).
4. Install `InkSVG.ipa` onto your iPad using **SideStore** or **AltStore** (or sign for **TestFlight** if you have an Apple Developer account).
