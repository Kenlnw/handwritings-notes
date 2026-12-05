# InkSVG for iPadOS

Native Swift (SwiftUI + UIKit) handwriting & infinite-canvas mindmap app that stores every note as a standalone, portable `.svg` file inside a selectable local workspace folder.

## Features
- **True Native iPadOS App**: 120Hz/240Hz coalesced Apple Pencil input with streamline smoothing, `Pencil Only` palm rejection, Apple Pencil double-tap (Pen ↔ Eraser), Read Mode, and 2-finger pinch-to-zoom & pan on an infinite GPU-composited canvas.
- **Full Note-Taking Toolset**: Pen, Highlighter, Eraser, Lasso select/move/scale/recolor/duplicate, Shapes (Line, Arrow, Rect, Ellipse), inline Text, and embedded Images (Clipboard, Photo Library, or Files).
- **Portable `.svg` Format**: Paper background, guide preference, smooth Bezier strokes, explicit arrowheads (no `<marker>`), native `<text>`/`<tspan>` (no `<foreignObject>`), and embedded data-URI images, viewable in iPad Files Quick Look, browsers, and desktop apps.
- **Selectable Local Workspace**: Browse folders directly in `Files → On My iPad → InkSVG` by default, or tap **Open Folder…** to pick any folder on your iPad or iCloud Drive (VS Code / Obsidian style).

## Build `.ipa` via GitHub Actions (No Mac Required)
1. Push this repository to GitHub (`main` branch).
2. Open the **Actions** tab → **Build iPad IPA** (runs automatically on push, or trigger manually).
3. Download the `InkSVG-iPad-IPA` artifact (`InkSVG.ipa`).
4. To publish a permanent release, push a version tag (e.g. `git tag v1.0.0 && git push origin v1.0.0`) — the workflow automatically creates a GitHub Release with `InkSVG.ipa` attached.
5. Install `InkSVG.ipa` onto your iPad using **SideStore** or **AltStore** (or sign for **TestFlight** if you have an Apple Developer account).
