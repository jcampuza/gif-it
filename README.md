# Gif It

Gif It is a small, native macOS menu-bar app for recording a window or an
entire display as a GIF or MP4. It captures the cursor and optional click
rings, then copies the result to the clipboard or saves it to a folder.

The app is built with SwiftUI, AppKit, ScreenCaptureKit, AVFoundation, and
Image I/O. It has no third-party dependencies and does not require an Xcode
project.

## How it works

Start a recording with a global shortcut or the corresponding menu-bar command.

| Menu command | Default shortcut | What gets recorded |
| --- | --- | --- |
| **Capture Frontmost Window** | `Control-Option-G` | The window already in front |
| **Capture Current Screen** | `Control-Option-Shift-G` | The entire display under the pointer at the start |

On a laptop with one display, **Capture Current Screen** selects it automatically.
With several displays, move the pointer to the one you want before pressing
the shortcut. Moving the pointer later won't switch the recording to a different
display. Gif It asks macOS to exclude its own windows. If macOS can’t exclude
the floating Stop control, Gif It hides it during screen capture.

To record a background window, choose **Choose Window to Capture…** and use
macOS's **Share This Window** control.

Press either shortcut, choose **Stop Recording**, or use the floating Stop
control to finish. Gif It converts and delivers the recording immediately.

Change either shortcut in **Settings → Shortcuts**. Existing window shortcuts
are preserved. If the window shortcut already uses `Control-Option-Shift-G`,
the screen shortcut starts as `Control-Option-G`.

## Preview and drag

A thumbnail appears at the bottom right after a window or screen recording
finishes exporting. Click it to play the GIF or MP4 in Quick Look, or drag
it into Finder or an app that accepts files. Dragging copies the file and
leaves the cached original available. The thumbnail disappears after six
seconds and stays visible while you hover over it.

Choose **Preview Last Recording** in the menu bar to reopen the latest recording
without saving or pasting it. After a relaunch, Gif It looks for the newest
finished recording still in its cache.

## Features

- Frontmost-window capture with no picker to click through
- Full-screen capture of one display, selected by pointer location
- Optional macOS single-window picker for background windows
- GIF and silent MP4 output
- Cursor capture and native mouse-click rings
- Separate configurable global shortcuts for window and screen capture
- Clipboard delivery or a persistent destination folder
- Floating recording indicator and menu-bar status
- Automatic stop after 30 seconds
- **Re-copy Last Recording to Clipboard** to restore a recording after the
  clipboard has moved on
- Recovery through **Save Last Recording As…** when conversion or delivery
  fails after a usable recording exists
- No network access, telemetry, or external encoder

## Requirements

- macOS 15 or newer
- Swift 6.2 and a compatible macOS SDK
- Screen Recording permission for the packaged application

## Download

ARM-based Mac builds are available from
[GitHub Releases](https://github.com/jcampuza/gif-it/releases/latest). Download
the release ZIP, extract `Gif It.app`, and move it to `/Applications`.

Release builds are currently ad-hoc signed rather than Apple-notarized. On the
first launch, macOS will block the app because it is from an unidentified
developer. After attempting to open it, go to **System Settings → Privacy &
Security** and choose **Open Anyway**. You only need to approve that downloaded
build once.

## Build and run

Create and run the packaged debug app:

```sh
swift test
./scripts/build-debug.sh
open "$HOME/Applications/Gif It Debug.app"
```

Create the optimized local release:

```sh
./scripts/build-release.sh
open "$HOME/Applications/Gif It.app"
```

The scripts install the bundles at:

- `~/Applications/Gif It Debug.app`
- `~/Applications/Gif It.app`

Set `GIF_IT_APP_PATH` to install somewhere else or
`GIF_IT_SIGNING_IDENTITY` to select a specific signing identity.

## Screen Recording permission and signing

macOS associates Screen Recording permission with a packaged app's bundle ID
and signing identity. Always test capture through the packaged app rather than
running the SwiftPM executable directly.

Debug and release use separate bundle identifiers and therefore receive
permission independently:

- `com.josephcampuzano.gif-it.debug`
- `com.josephcampuzano.gif-it`

For stable local permissions, create the reusable development identity once:

```sh
./scripts/setup-dev-signing.sh
./scripts/signing-status.sh
```

The first signed build may ask for the login keychain password. Choose
**Always Allow** so `/usr/bin/codesign` can reuse the development key without
prompting on each build.

On the first capture, macOS prompts for Screen Recording access. If macOS asks
for a relaunch after access is granted, quit and reopen the corresponding
packaged app.

## Recording defaults

- Format: looping GIF
- Destination: clipboard
- Capture: H.264 at 30 fps, maximum 1920×1080
- GIF conversion: Medium (20 fps, maximum 1,280-pixel edge)
- Cursor and click rings: enabled
- Maximum duration: 30 seconds
- Audio: disabled

Choose **Settings → Output → GIF quality** based on the motion and detail
you need. The pixel limit applies to the longest edge. Gif It preserves
the aspect ratio and never enlarges the source.

| Preset | Target fps | Longest edge | Good for |
| --- | ---: | ---: | --- |
| Low | 10 | 640 px | Small files and simple steps |
| Medium | 20 | 1,280 px | Everyday demos and code walkthroughs |
| High | 30 | 1,920 px | Short animations, scrolling, and detailed interfaces |

High takes longer to export and can produce large files. For a long animation
or a screen with gradients, MP4 keeps more color detail and usually produces a
smaller file. The GIF quality setting has no effect on MP4 recording.

GIF clipboard delivery publishes both GIF data and a file URL. MP4 clipboard
delivery publishes a persistent file URL. Clipboard artifacts are retained in
the app cache for compatibility with applications that read them after the
paste operation. The most recent recording is exempt from cache pruning and can
be put back on the clipboard at any time with **Re-copy Last Recording to
Clipboard**.

## Failure recovery

Recording shutdown is idempotent and bounded while waiting for the recording
output to finalize. Startup cancellation, native Stop Sharing, duplicate stop
requests, stale ScreenCaptureKit callbacks, conversion errors, and destination
errors all converge through the same cleanup and recovery flow.

If a usable recording exists after a failure, it remains available from the
menu through **Save Last Recording As…**. Empty and abandoned working files are
removed automatically. Save As stages its copy before atomically replacing an
existing destination.

## Architecture

The Swift package is split into three targets:

- `GifItCore` contains settings, capture state, artifact naming, and recovery
  policies without AppKit or ScreenCaptureKit dependencies.
- `GifItMac` contains ScreenCaptureKit recording, media conversion, clipboard
  and filesystem delivery, permissions, global shortcut registration, and the
  recording panel.
- `GifItApp` contains the SwiftUI menu-bar app, Settings UI, and main-actor
  workflow coordination.

Window selection, the system picker, and display selection each provide a
ScreenCaptureKit content filter to the same recorder. They share recording
limits, conversion, delivery, and recovery.

Recording and conversion work run through isolated async services. The app
workflow uses explicit state transitions and injectable service boundaries so
failure behavior can be tested without a live capture session.

## Development

Run the full checks with:

```sh
./scripts/verify.sh
swift build -c release
```

The test suite covers display selection, shortcut migration, settings persistence,
state transitions, startup cancellation, stale session events, repeated stops,
recovery policy, clipboard failures, folder failures, atomic file replacement,
cache pruning, and GIF metadata.

## Pull requests and releases

Every pull request runs the versioning tests, Swift formatting checks, Swift
tests, and an optimized build on macOS. These checks have read-only access.

Every push to `main`, including a merged pull request, starts a release. Runs
queue so that each build can see the tags published by earlier runs. The next
version increments the patch number of the highest stable `vMAJOR.MINOR.PATCH`
tag. For example, `v0.1.2` becomes `v0.1.3`. A repository without a version tag
starts at `v0.1.0`.

The release workflow reruns the checks, builds the ad-hoc-signed ARM64 app,
verifies its signature, metadata, and ZIP checksum, then tags the tested commit.
The [GitHub release](https://github.com/jcampuza/gif-it/releases/latest) includes
the app ZIP, its SHA-256 checksum, and generated release notes.

To set a specific version, push a stable version tag such as `v1.0.0` on the
intended commit. The same workflow publishes that version. To retry a failed
release, rerun its job in GitHub Actions. The workflow reuses a tag already on
that commit and skips a release that has already been published.

## Current scope

Explicit window selection uses Apple's system content-sharing picker. The
picker, its ordering, and its **Share This Window** confirmation UI are owned by
macOS and cannot be restyled or reordered by the app, which is why the window
shortcut resolves the frontmost window itself instead.

Region capture, audio, trimming, captions, editing, launch at login, App Store
sandboxing, and an alternate custom window picker are not currently included.
