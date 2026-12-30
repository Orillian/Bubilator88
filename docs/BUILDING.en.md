# Build It Yourself and Develop Your Own Version

[日本語](BUILDING.md) | English

To build from source, clone this repository and run one script. You do not need to join the Apple Developer Program.
To change the emulation itself, also clone the core ([Bubilator88Core](https://github.com/bubio/Bubilator88Core)) next to it.
Before distributing your own app, read [What to Change Before Distributing](#what-to-change-before-distributing) and [License](#license).

This guide covers the macOS version. For Windows, see [the Windows build guide](development/windows/BUILDING.md) (in Japanese).

## Requirements

- An Apple Silicon Mac with macOS 26.0 or later
- Xcode 27 (checked with 27.2)
- The Metal Toolchain, which does not come with Xcode. Install it once:

  ```sh
  xcodebuild -downloadComponent MetalToolchain
  ```

- PC-8801 ROMs to run the emulator. The [README](../README.en.md#rom-files) says where to put them

## Building

```sh
git clone https://github.com/bubio/Bubilator88.git
cd Bubilator88
bash scripts/build_macos.sh --core pinned --configuration Release --exclusivity unchecked
```

When it finishes, it prints where the `.app` is and the command that launches it. The version of the core known to work is fetched automatically.

- Do not pass `--recurse-submodules`. `docs/develop` is a private repository, so the clone would fail. It is fine to leave it empty.
- You do not need Git LFS. It only holds training checkpoints for the AI models and the models for the Windows version.

## Developing in Xcode

| To change | Open | Core used |
|---|---|---|
| The app (screen, sound output, input, settings) | `Bubilator88.xcodeproj` | The pinned version, fetched automatically |
| The core too (CPU, sound chip, FDC, rendering) | `Bubilator88Dev.xcworkspace` | The `Bubilator88Core` next to it |

To change the core too, put the two repositories side by side.

```sh
git clone https://github.com/bubio/Bubilator88.git
git clone https://github.com/bubio/Bubilator88Core.git
open Bubilator88/Bubilator88Dev.xcworkspace
```

- **Keep the core's folder name `Bubilator88Core`.** Xcode uses the folder name to match your local core to the one it would fetch. A fork of the core works as is when cloned under this name.
- **In a Debug build of `Bubilator88.xcodeproj`, the core is about ten times slower.** To run at full speed, use the workspace or build in Release.
- **Change the signing settings.** The project is set to the author's team. Choose "Sign to Run Locally" under Signing & Capabilities for each target. To sign with your own team, change the bundle identifiers to your own as well.

You can build the same setup as the workspace from the command line.

```sh
bash scripts/build_macos.sh                            # local core, Debug
bash scripts/build_macos.sh --configuration Release    # local core, Release
```

## Where the Code Is

| Location | Contents |
|---|---|
| `Bubilator88/App`, `Views` | Menus, settings and screens |
| `Bubilator88/ViewModel` | Running the core, and most of the app's features |
| `Bubilator88/Rendering` | Metal rendering, screen filters, AI upscaling and video recording |
| `Bubilator88/Audio`, `Input` | Sound output and recording, keyboard and controllers |
| `Bubilator88QuickLook*`, `Bubilator88VGMPreview`, `Bubilator88Widget` | Finder thumbnails and previews, and the widget |
| `../Bubilator88Core/Sources` | The emulation core |

The core is a Swift package of its own, so you can also use it in another app. See [its README](https://github.com/bubio/Bubilator88Core#readme) (in Japanese).

## Tests

```sh
swift test --package-path ../Bubilator88Core   # the core
scripts/app_tests.sh --unit                    # the app; needs the local core
```

Change the signing settings as described above before running the app's tests. Do not run `xcodebuild test` directly: it launches the real app, which overwrites your own save states and settings. `app_tests.sh` puts them back afterwards.

## What to Change Before Distributing

As it stands, your app shares its data and identifiers with the official one. On a Mac with both, they affect each other, and update notices point to the official version.

| What | Where |
|---|---|
| Bundle identifiers | Everything in `project.pbxproj` that starts with `com.bubio.Bubilator88`. `Shared/DiskThumbnailSetting.swift` and `Bubilator88QuickLook.entitlements` hold the same value to read the settings, so change them to match |
| Where updates are checked | `ReleaseFeed.url` in `Bubilator88/Utilities/UpdateChecker.swift` |
| Data folder (`Application Support/Bubilator88`) | The app, `Shared/` and each extension's `.entitlements`. Search for `"Bubilator88"` and `Application Support/Bubilator88` |
| URL scheme (`bubilator88://`) | `Bubilator88/Info.plist`, plus the scheme checks and the widget's links, which a search for `"bubilator88` finds |
| File type identifiers (`com.bubio.bubilator88.*`) | The `Info.plist` of the app and of each extension, and the Swift code that uses the same strings |
| Discord application ID | `Bubilator88/Utilities/DiscordPresence.swift` |
| Download location of the AI model (Quality) | `Bubilator88/Rendering/AIModelStore.swift` |
| Name and icon | Wherever "Bubilator88" is shown, and `Bubilator88/Resources/AppIcon.icon` |

Siri and Shortcuts actions do not work in an app signed without a Team ID. Gatekeeper blocks an app that is not notarized the first time it is opened on another Mac.

## License

- Bubilator88 and the core are under the [GPL v2](../LICENSE). If you distribute a modified version, provide its source code under the same terms.
- fmgen, the FM sound engine, has further terms. Credit the author and the copyright, distribute your app as free software, state what you changed, and include the accompanying document unaltered. Using it in commercial software, shareware included, needs the author's agreement beforehand. The original text (in Japanese) is `Sources/FMSynthesis/fmgen-readme.txt` in the core.
- Do not bundle PC-8801 ROMs.
