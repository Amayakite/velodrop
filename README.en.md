# VeloDrop

English · [简体中文](README.md)

VeloDrop is a native macOS download manager built to keep memory use low between downloads. Browser and terminal downloads share one queue, with support for parallel connections, pause and resume, and scheduled starts.

**[Download the latest DMG](https://github.com/Amayakite/velodrop/releases/latest)** · [Browser setup](#connect-a-browser) · [Command line](#command-line)

## Memory use

The download engine starts on demand and exits when the queue clears. The app stays ready for the next browser download.

| Scenario | Measured result |
| --- | ---: |
| Idle for 10 minutes after downloading | **58.8–59.8 MiB** resident memory (RSS) |
| Downloading and verifying a 128 MiB file | **86.1–87.4 MiB** peak combined RSS |
| Time from file saved to engine exit | **1.03–1.11 seconds** |

Two runs of a 0.13.0 development build on an M2 MacBook Air with 24 GB of memory and macOS 15.8.3, using a local download server. RSS covers the app, engine, connector and CLI. The figures exclude the browser. [Benchmark script](Scripts/performance-baseline.py) · [Full measurements](docs/PERFORMANCE.md)

![VeloDrop 0.12.0 in light mode, with a status sidebar and a library showing completed files and two paused downloads](docs/images/download-library-en.jpg)

## First download

1. Download the DMG from the release assets, open it, and double-click **Install VeloDrop**. The prebuilt app requires Apple silicon and macOS 14 or later. GitHub builds are ad-hoc signed and have yet to be notarized by Apple.
2. Open VeloDrop and press **⌘N**. Paste one HTTP or HTTPS URL per line, choose a destination, and start the download. You can also drag links into the library.
3. Open a task to see its speed, estimated time remaining, and active connections. Adjust the connection limit (1–16 per file) during a transfer. Resuming depends on the server supporting byte ranges.

## Connect a browser

In **Settings → Browsers**, select your browser and follow its connection instructions.

- **Chrome, Edge, Brave or Vivaldi.** Copy the extension path using the button in VeloDrop. On the browser’s extensions page, enable Developer mode and choose **Load unpacked**. In the macOS folder picker, press **⇧⌘G**, paste the path, press Return, then select the folder.
- **Firefox.** If your build includes a signed extension, open it from Settings. For a temporary installation, open `about:debugging`, select **This Firefox → Load Temporary Add-on**, then choose the extension’s `manifest.json`. Repeat after restarting Firefox.

Choose **Test Download** in VeloDrop to check the connection with a local file. By default, VeloDrop prompts before taking over eligible downloads of at least 2 MiB. Change the filename or destination in that window, or hand the task back to your browser. Site and file-type rules let you keep selected downloads in the browser. Forwarding browser session headers is opt-in. [Privacy policy](docs/PRIVACY.md)

## Recovery and verification (0.13)

If the Mac loses its connection, active and queued downloads wait for the network. Manually paused tasks stay paused. In a browser confirmation window, Escape returns the file to the browser. Additional requests wait while you edit the current filename.

For an installer or disk image, paste the publisher’s SHA-256 in **New Download** or the browser dialog’s **Download Options**. A checksum mismatch fails the task before the file reaches the destination. From the terminal, use `vd --wait --sha256 "$SHA256" "$URL"` with one URL.

For an expired URL, choose **Replace Download Link** in a paused or failed task. Reuse requires saved segments, a pinned SHA-256 and a server returning a matching representation digest and byte range. Otherwise you can explicitly start a fresh download and keep the old task. [Performance measurements](docs/PERFORMANCE.md)

## Work with the queue

| To… | Use… |
| --- | --- |
| Keep bandwidth free during a call | ⇧⌘T to toggle the temporary speed limit |
| Start a queued file first or later tonight | Drag it up the queue or choose **Start Later** |
| Find and preview a file | ⌘F to search, Space for Quick Look, ⌥⌘R to reveal it in Finder |
| Clean up several downloads | Select multiple items and choose **Remove from List** or **Move to Trash**. Undo with ⌘Z. |
| Adjust the workspace | Control-click the toolbar to customize it. Open Appearance settings for text size, colors and gestures. |

## Command line

Install the terminal command in **Settings → General → Terminal**. Enable the optional short command to use `vd`. If your shell cannot find the command, add `export PATH="$HOME/.local/bin:$PATH"` to its startup file and reopen the terminal.

```sh
vd --connections 8 --dir ./packages 'https://example.com/archive.zip'
velodrop --no-ui --wait 'https://example.com/a.zip' 'https://example.com/b.zip'
```

Replace the example URLs with file links. By default the CLI skips confirmation, opens the library, and selects the new tasks. Relative paths start from the shell’s current directory. Each submitted task ID is printed on its own line. Use `--no-ui` to keep the window in the background and `--wait` to wait for the batch. Exit status is 0 for success, 1 for a failed or cancelled download or submission error, and 2 for invalid arguments.

## Build from source

On a Mac with macOS 14 or later, Swift 6 and Apple Command Line Tools, run the following from the repository root. The packaging script produces a DMG for the build machine’s architecture in `.dist/`.

```sh
swift run -c release VeloCoreChecks
Scripts/package.sh
```

[Releases](https://github.com/Amayakite/velodrop/releases) · [CI](.github/workflows/ci.yml) · [Release guide (Chinese)](docs/RELEASING.md)
