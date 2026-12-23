<p align="center"><img src="docs/icon.png" width="160" alt="smokey app icon"></p>

# smokey

A native macOS app that adds captions to videos. Speech is recognized by a Whisper model running on your Mac. There are no accounts, paid APIs or telemetry. The network is used only to fetch dependencies when building and the model before the first transcription.

The name is a Polish pun: a speech bubble is *dymek*, a small puff of smoke, so a caption is a *smokey*.

![The smokey editor: a video with a highlighted caption, the style panel and the timeline](docs/editor.png)

## Screenshots

Captions can be moved and rotated directly on the video, also in vertical clips:

![A vertical video with a rotated caption in the Stickers style](docs/vertical.png)

Six of the 14 styles, as frames from exported videos (Neon, Paper, Headline, Typewriter, Handwriting, Candy):

![Six caption styles on the same video frame](docs/styles.png)

## Requirements

- a Mac with Apple Silicon and macOS 14 or later
- Xcode with its license accepted (built with Xcode 27.3)
- about 2 GB of free space for the model

## Getting started

```bash
./build.sh
open dist/smokey.app
```

`build.sh` uses `xcodebuild` and a local (ad hoc) signature, so you don't need an Apple Developer account. If Xcode is not ready, the script builds with the Command Line Tools.

The first transcription downloads the model (1.6 GB) to `~/Library/Application Support/smokey/Models`. macOS then prepares it for the chip in your Mac, which can take a few minutes. Later transcriptions work offline.

## How to use it

1. Drop an MP4 or MOV file on the window.
2. Choose the spoken language and click **Transcribe**.
3. Make all your corrections on the timeline below the video:
   - **text:** double-click a caption or a single word and type. Tab moves to the next caption, Return finishes, Esc reverts,
   - **length:** drag the edge of a caption; its neighbor gives up room,
   - **position:** drag the middle of a caption,
   - **highlight timing:** drag the boundary between two words,
   - **cutting:** place the playhead and press B; the caption is cut at the nearest word boundary,
   - **new caption:** double-click an empty spot on the caption lane,
   - **deleting:** select a caption or a word and press Backspace.
4. Scroll and zoom the timeline with the trackpad (or ⌘ and the mouse wheel). **Split…** sets how many words and lines one caption can have.
5. Place captions directly on the video: drag one to move it, or drag the round handle to rotate it. It catches at the center and at right angles; hold Shift to rotate in 15° steps. The text always stays inside the frame. The **Position** section has the same settings as sliders.
   The menu next to the time sets the preview size: **Fit** or 12.5% to 200%. A preview larger than the window moves when you scroll or drag beside the caption.
6. Pick one of the 14 styles or make your own. A style keeps the position you set by hand. The switch above the styles decides whether changes, including the position, apply to the **Whole video** or only to **This caption**. A caption with its own style has a palette icon on the timeline.
7. To make one word stand out, click it on the timeline and set its highlight and color under **Selected word**. The highlight can show only while the word is spoken or for the whole caption.
8. Choose MP4 with burned-in captions or SRT from the **Export** menu.

| Shortcut | Action |
| --- | --- |
| Space | play or pause (except while typing) |
| ←, → | previous, next frame |
| ↑, ↓ | previous, next caption |
| Return | edit the selected caption or word |
| B or ⌘B | cut the caption at the playhead |
| Backspace | delete the selected word or caption |
| ⌘N | add a caption at the playhead |
| ⌘J | merge with the next caption |
| ⌘[, ⌘] | start or end the caption at the playhead |
| Esc | deselect |
| ⌘O | open a video or project |
| ⌘S | save the project (JSON) |
| ⌘E | export MP4 |
| ⇧⌘E | export SRT |
| ⌘+, ⌘−, ⌘0 | preview larger, smaller, fit |
| ⌘Z, ⇧⌘Z | undo, redo |

## Languages

The interface is available in English, Polish, German, French and Spanish. It follows the language of macOS; to use another one, choose **smokey › Language**.

The texts in the code are English and serve as keys for `Support/<language>.lproj/Localizable.strings`. When building with Xcode, `build.sh` fails if a translation is missing, unused or has different placeholders. To add a language, add its folder in `Support`, its code in `Support/Info.plist` and a case in `AppLanguage`.

The spoken language is a separate setting: you can choose one of 14 languages or have it detected.

## Tests

```bash
./test.sh
```

```bash
./scripts/e2e.sh
```

`test.sh` runs the unit tests and the editor tests, which send mouse and key events to an invisible window. `e2e.sh` generates videos with Polish speech (it needs a Polish `say` voice), runs them through transcription and export, and then checks on the frames that the captions are visible, well placed and match the preview. It covers landscape, portrait with rotation metadata, HDR and a video without sound.

## Structure

- `Sources/SmokeyCore`: transcription, splitting into captions, retiming, layout, export, SRT and projects
- `Sources/smokey`: the SwiftUI interface
- `Sources/smokey-cli`: a tool for the end-to-end tests
- `Support`: `Info.plist` and translations

`CaptionLayout` and `CaptionLayers` are shared by the preview and the export. The export draws the Core Animation layers on every frame itself, because `AVVideoCompositionCoreAnimationTool` returns white frames for HDR sources.

## Known limitations

- HDR videos are exported in SDR (BT.709). There are no HDR captions.
- Video is encoded again: as HEVC when the source is HEVC or has a side longer than 4096 px, otherwise as H.264. AAC audio is copied unchanged, other formats are converted to AAC.
- Only the first video track and the first audio track are exported. Chapters and other metadata are not carried over.
- Odd dimensions are reduced by 1 pixel, as the codec requires.
- Whisper sometimes gets rare words wrong and can add text during long silence or music.
- Loading the model cannot be interrupted. After a cancel it finishes in the background.
- Word times after a text change are estimated from the length of the words.
- Changing the font size does not split the captions again. Use **Split…** above the timeline for that.
- The app has a local signature. On another Mac, Gatekeeper will block the first launch.

## License

[MIT](LICENSE)
