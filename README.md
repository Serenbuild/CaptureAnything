# CaptureAnything

[![macOS build](https://github.com/Serenbuild/CaptureAnything/actions/workflows/mac.yml/badge.svg?branch=main)](https://github.com/Serenbuild/CaptureAnything/actions/workflows/mac.yml)
[![Preview v0.8.0](https://img.shields.io/badge/preview-v0.8.0-d1244f?style=flat)](https://github.com/Serenbuild/CaptureAnything/releases)
[![License: MIT](https://img.shields.io/badge/license-MIT-green?style=flat)](LICENSE)
![macOS 14+](https://img.shields.io/badge/macOS-14%2B-30383c?style=flat&logo=apple&logoColor=white)
![Apple Silicon | Intel](https://img.shields.io/badge/arch-Apple_Silicon_%7C_Intel-456a76?style=flat)
![Swift · AppKit](https://img.shields.io/badge/Swift-AppKit-e05a35?style=flat&logo=swift&logoColor=white)

**Screenshots, text recognition, scrolling captures and screen recording for the Mac.** Everything happens on your machine, and you hardly notice it is there.

**English** · [简体中文](README.zh-CN.md) · [Releases](https://github.com/Serenbuild/CaptureAnything/releases) · [Report an issue](https://github.com/Serenbuild/CaptureAnything/issues)

<p align="center">
  <img src="docs/images/capture-en.png" width="900" alt="CaptureAnything capture view with a selected window, annotations, a masked phone number and the toolbar">
  <br>
  <sub>The capture view with annotations, rendered from sample data</sub>
</p>

Built with Swift / AppKit, ScreenCaptureKit and Vision; the resident process is written in C. No third-party runtime libraries, accounts, analytics or paid tiers. The only network access is checking for and downloading updates.

The interface is available in **English and Simplified Chinese**. It follows your system language at first; switch with **中文 / EN** at the top right of the library or the getting started guide, and everything, including the menu bar menu, changes at once.

## Getting started

Download the DMG for your chip from [Releases](https://github.com/Serenbuild/CaptureAnything/releases) — `…-apple-silicon.dmg` (M series) or `…-intel.dmg` (see Apple menu → About This Mac) — and drag the app to Applications. You can also [build it from source](#build-from-source).

The app is not notarized by Apple, so macOS blocks the first launch. On macOS 15 or later, open it once, then click **Open Anyway** under System Settings → Privacy & Security. On macOS 14, right-click the app in Applications and choose **Open**.

The first launch opens with a video of just over a minute, with music and with subtitles in English and Chinese: start a capture, frame a window, copy text, annotate, mask a phone number, paste, make a scrolling capture (down or right), switch between the four themes. Click it to pause, drag the progress bar to seek, and use the speaker button to mute it. It is part of the app and plays offline. **Next** lights up when it ends; **Skip Video** passes it. The guide then helps you allow screen recording and ends with a cheat sheet. **Let Me Try** on that last page lets you do the same steps by hand on a sample screen, which needs no permission and leaves your clipboard and library alone. You can skip the whole guide too, and replay it any time with **Getting Started…** in the menu. After that the app only adds a viewfinder icon to the menu bar and opens no window. Click the icon to run the actions below, change shortcuts, replay the guide, check the version or quit. Opening the app again while it is running (Launchpad, Spotlight) shows the library.

**Screen Recording permission.** In the guide, or on your first capture, click **Open System Settings**. The app places a small panel next to System Settings: drag its icon into the list and turn the switch on. If dragging fails, click **Add to the List**. Accessibility permission works the same way.

Preview builds are ad hoc signed. The Intel build has not been verified on Intel hardware yet. **macOS treats every new version as a new app**: if it still reports a missing permission after you granted it, delete the old entry under Privacy & Security → Screen Recording and add it again.

**There is one shortcut to remember**: ⌥⌘A starts a capture. Frame the area first, then decide what to do with it: press Return to copy the image, or use the toolbar to recognise text, capture a scrolling page, record, pin or save. Scrolling captures and recordings have their own Done and Stop buttons. ⌥⌘E opens the library, which is also in the menu bar.

| Shortcut | Where it works |
| --- | --- |
| ⌥⌘A | Anywhere: start a capture |
| ⌥⌘E | Anywhere: open the library |
| ⌥⌘O | In the capture view only: recognise text in the selection (same as the toolbar button and the O key) |

All three can be changed or disabled (press Delete) on the settings page. A combination needs at least ⌘, ⌥ or ⌃; F1–F20 can be used alone. To record a shortcut that macOS already uses, turn it off in System Settings first. The settings page marks shortcuts taken by macOS or held exclusively by another app; macOS offers no way to detect other overlaps.

## Framing

- Move the pointer over a window to preselect it. **Click** to accept, **drag** for a custom area, press **Space** for the whole screen.
- With Accessibility permission (granted from the library's settings page), controls and content blocks inside a window can be picked too. **Scroll** to change level, **Tab** to switch between window and element. How fine this gets depends on the target app.
- A magnifier shows a pixel grid, the colour and the position; **C** copies the colour value and **Shift** switches between HEX and RGB.

Once an area is selected, the toolbar appears beside it:

| Key | Action |
| --- | --- |
| Return / double click / ✓ / ⌘C | Copy to the clipboard and finish (also saved to the library by default) |
| 1–9 | Rectangle, oval, arrow, pen, highlighter, text, number, pixelate, solid mask |
| V | Back to moving and resizing the selection |
| M / O / L / R / P (optional, the buttons do the same) | Auto mask / recognise text / scrolling capture / record / pin to screen |
| ⌘S | Save as |
| ⌘Z / ⇧⌘Z / Delete | Undo / redo / delete the selected annotation |
| Right click / Esc | Frame again / discard |

Finishing, saving (⌘S) and pinning (P) all put the image on the clipboard and, depending on your settings, save it to the library. Cancelling the save panel does not lose the image. Clicking Done on a scrolling capture copies it too. A copy that takes a moment, such as a very long image or recognised text, never replaces something you copied in the meantime.

Drag an existing annotation to move it, double-click text to edit it, hold Shift for squares, circles and 45° arrows.

**Pins.** You can pin several images at once. Drag to move; scroll, pinch or press ⌘+ / ⌘- to zoom, ⌘0 for the original size, ⌘-scroll for opacity. Close with the ✕ in the top right corner on hover, a double click, Esc or ⌘W (after clicking the pin once). The context menu can close all pins. Images in the long screenshot editor and the library can be pinned as well.

**Selecting text.** After framing, drag across text in the image to select it; it is copied when you release, with no ⌘C needed. ⌘A selects all. Return then closes and keeps the text on the clipboard; clicking empty space clears the selection. **Double-clicking a spot with no annotation** copies the image and finishes; double clicks on an annotation keep their usual behaviour (a text annotation opens for editing). Dragging outside text still moves the selection, and ⌥-drag moves it from over text. Text hidden by pixelation or a solid mask cannot be selected. Recognition runs on your Mac.

**Recognise text** (**Text** on the toolbar). Use this to review or edit text before copying it. Frame the area and click the button (or press O or ⌥⌘O), edit in the result window, then click Copy or press ⌘↩. Tick **Don't show again** to copy straight away next time; you can turn the window back on in settings.

**Scrolling capture** (**Scroll** on the toolbar). Frame the area that scrolls and click the button. Scroll down yourself with a mouse or trackpad, or click **Auto scroll** (needs Accessibility permission) to have the page move down smoothly. Stop whenever you like: press Esc or Space, click, scroll yourself or move the pointer away, then continue if you want. It stops by itself at the end; click Done to copy the whole image.

**Capturing sideways.** For wide tables, timelines and boards, click **→ Right** on the control bar before you start scrolling. Scroll right with a trackpad or ⇧ and the wheel, or use Auto scroll. Everything else works the same way: a frozen first column is kept only once. The direction is fixed once a second screen has been joined; to change it, cancel and start again.

Sticky headers and fixed footers are kept only once. A fixed sidebar may repeat, so frame just the main content. Frame what actually scrolls and leave out scroll bars. When scrolling by hand, go slowly and keep more than half a screen of overlap; if it reports that a frame was not stitched, scroll back to the previous position. Scrolling captures and recordings read the live screen, so annotations and masks you have drawn are not carried over; the app tells you first and continues on the second click. Choosing Edit stores the original in the library before the editor opens, if automatic saving is on. Scrolling goes down or right, one direction per capture, up to 80,000 pixels in length or 512 MB of pixels, whichever comes first: a downward capture reaches 80,000 pixels at up to 1,677 pixels wide, about 44,000 at 3,024 wide. A capture to the right is limited by its height in the same way. Annotating and exporting an image near that limit temporarily uses about 1.7 GB of memory, and some apps cannot paste an image that large; take the file from the library instead.

**Editing annotations.** Finished annotations have handles: drag the annotation to move it, drag a dot to resize it (the corners of text and number marks scale them), press Delete to remove it, double-click text to change it. Annotations can also be dragged while the arrow (move selection) tool is active. Text gets a contrasting backdrop: white behind red, blue and black, dark behind orange, green and white.

## Library

Files live in `~/Pictures/CaptureAnything/YYYY-MM/`, named with the time and the source app; there is no database. To keep them somewhere else, choose **Settings → Save to**: captures then go in a `CaptureAnything` folder inside the one you pick, and earlier files stay where they were. If that folder goes missing, for example on an unplugged drive, the app says so instead of saving elsewhere. The library can search by name, filter by type, rename, drag to other apps, export GIF and move files to the Trash.

If you would rather not keep screenshots, turn off automatic saving in settings. Recordings are always written to this folder.

## Appearance

The library and settings share a design with ToDoAnything and LaunchAnything, with four themes: Rose Whisper (default), Fields of Light, Moonlit Ink and Pine Spring. The getting started guide is the exception: it stays white with rose accents to match its video, whatever the theme. The selection border follows the theme's accent colour unless you pick a preset or custom colour.

In the library, ⌘, opens settings, ⌘1–⌘4 switch between all / screenshots / scrolling captures / recordings, and ⌘F searches.

## Screen recording

Records the selected area to H.264 MP4 at 30 frames per second. The file is on the clipboard when you finish, ready to paste. System audio is off by default and can be enabled in settings. The microphone is not supported yet. GIFs are exported from the library, up to 60 seconds. The file is made playable every two seconds, so if recording is cut short, for example by a full disk or a crash, the part before that is kept.

## Mask before you share

- To hide account numbers, IDs or passwords, use the **solid mask**. Pixelation only lowers the resolution.
- Auto mask (M) covers mainland China mobile numbers, some Chinese ID numbers, long numbers, email addresses, IPv4 addresses and labelled fields, including forms with the value in a column further right. Click a box to exclude it, press Return to confirm. It cannot find everything: handle photos, faces, QR codes and signatures yourself.
- Text recognition reads the current image including your annotations, so masked content is not read. It does not mask anything by itself.
- The clipboard is written with `currentHostOnly`. Clipboard managers and other local apps may still record it. If the folder you save to (`~/Pictures` by default) syncs to a cloud service, so do your screenshots.

## Resource use

The resident process holds only the menu bar icon and the shortcut listener, about 12 MB when idle (`phys_footprint`, measured on macOS 26). Capturing, recognising text and recording start a separate worker process that uses tens to hundreds of MB, then exits and returns the memory after 8 idle seconds. The worker stays while pins, a recording or a window are open. Each installer is about 6 MB, most of it the getting started video.

About half of the idle memory is the AppKit cost of the menu bar icon. Without the icon it is about 6 MB, but with one it cannot go below 10 MB (a minimal prototype measured about 11.7 MB).

## Versions and updates

**About CaptureAnything** in the menu bar shows the version and can check for updates. It also checks once a day by default (you can turn this off) and only adds an update item to the menu, with no pop-up. A download is installed only if it matches the SHA-256 published by GitHub and carries the author's Ed25519 signature, checked against a public key inside the app; otherwise the app opens the download page instead. The old version goes to the Trash.

Updates are read from this repository's GitHub Releases. Pre-releases are not offered in the app, so for now get new previews from the [releases page](https://github.com/Serenbuild/CaptureAnything/releases). Because builds are ad hoc signed, you need to grant Screen Recording again after an update.

To publish a version: change the version in `App/Info.plist` and the preview badge in both READMEs, commit, then push a tag with the same number (such as `v0.8.0`). `release.yml` builds both DMGs and creates a draft Release. Then run `bash Scripts/publish.sh v0.8.0` on your own Mac: it signs both DMGs with your private key, uploads the signatures and publishes the draft. For a pre-release, skip the signing and run `gh release edit v0.8.0 --draft=false --prerelease` instead.

Once, before the first full release, run `swift Scripts/updatekey.swift init`. It keeps the private key in `~/.captureanything-update-key` (back it up; never commit it or store it in CI) and writes the public key to `App/UpdateKey.swift`, which you commit.

## Build from source

```sh
bash Scripts/test.sh    # scrolling capture stitching core
bash Scripts/build.sh   # compile, self-test and make DMGs for both chips; add arm64 or x86_64 for one
bash Scripts/smoke.sh   # the resident process must stay under 14 MB
```

The self-test is a second build made by `build.sh`; its code is not shipped. It uses synthetic images only and never reads your desktop. To export renders of the interface, point `CAPTURE_RENDER_DIR` at an existing folder when running `build.sh`.

## Manual checks

What the self-test cannot cover, to be confirmed by hand after granting permissions:

1. Window preselection and framing on the built-in display, external displays and full screen apps, with no offset.
2. Typing annotations with a Chinese input method, with the candidate window visible.
3. Focus returning to the previous app after a capture.
4. Recording: length, picture quality, still frames, system audio.
5. Scrolling capture down and to the right, pins, Accessibility element detection.

## License

[MIT](LICENSE) © 2026 Seren
