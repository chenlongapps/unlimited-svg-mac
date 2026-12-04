# Unlimited SVG for Mac

[简体中文](README.zh-CN.md) · [Install](#install)

**Turn raster images into editable SVGs on your Mac.** Unlimited SVG is an unofficial, native macOS app that runs Baidu’s Unlimited-SVG model locally with MLX on Apple Silicon. Once a model is installed, you can convert images offline.

![Unlimited SVG for Mac demo showing an image converted to SVG and compared with the original](docs/assets/unlimited-svg-demo.webp)

## Install

You’ll need an **Apple Silicon Mac with macOS 27 or later**. We recommend **16 GB of unified memory**.

The app inside the DMG is ad hoc signed. The DMG is unsigned and the release has not been notarized by Apple.

Download `UnlimitedSVG.dmg` and `UnlimitedSVG.dmg.sha256` from the same release into one folder. In Terminal, open that folder and run the checks below. [GitHub Releases](https://github.com/chenlongapps/unlimited-svg-mac/releases)

```sh
shasum -a 256 -c UnlimitedSVG.dmg.sha256
hdiutil verify UnlimitedSVG.dmg
```

After both checks pass, open the DMG and drag **Unlimited SVG** into **Applications**. If macOS blocks the first launch, follow Apple’s instructions for opening the app from **System Settings → Privacy & Security**. You can also build the app locally. [Apple Support](https://support.apple.com/en-us/102445) · [Build from source](#build-from-source)

## Convert your first image

1. Open **Manage Models…** from the toolbar’s model menu. Download the recommended **MLX Q8** model or choose **Import…** to use an existing checkpoint folder.
2. Drag an image into the window, open it with `⌘O`, or paste it with `⌘V`.
3. Click **Generate SVG** or press `⌘↩`. The SVG streams in as it’s generated. Press `Esc` to stop and keep any usable partial result.
4. Compare the original and SVG side by side with synchronized zoom and a transparency grid. Open **Source** to inspect the markup, press `⌘⇧C` to copy it, or press `⌘S` to export the SVG.

The interface supports English and Simplified Chinese and follows your system language by default.

## Models and generation modes

| Model | Download size | Recommended unified memory |
| --- | ---: | ---: |
| MLX Q8 (recommended) | 3.57 GB | 16 GB |
| MLX BF16 | 6.68 GB | 16 GB |

With **Auto** selected, downloads try Hugging Face first and fall back to ModelScope. Downloads can resume and are verified with SHA-256. Checkpoints you import stay in their original folders. The default data directory is `~/Library/Application Support/UnlimitedSVG/`. You can change the location for future downloads in Settings. [Model catalog](UnlimitedSVG/Resources/Models.json)

- **Adaptive** is the default and can rewind and retry when it detects a generation loop.
- **Fast** runs a single generation pass.
- **Refine (Experimental)** evaluates the rendered SVG and keeps local repairs that improve the measured match to the input.

## Build from source

Use **Xcode 27** with the **Metal Toolchain**. Run these commands from the repository root.

```sh
scripts/test.sh
scripts/build-app.sh
scripts/package-dmg.sh
```

The scripts produce `dist/UnlimitedSVG.app` and `dist/UnlimitedSVG.dmg` for local testing. [Build, GPU tests, and release signing](docs/build-release.md)

## Technical details and credits

The app uses SwiftUI for the workspace, MLX Swift and Metal for inference, and WebKit for SVG preview. [Inference architecture](docs/inference.md) · [Validation and benchmarks](docs/validation.md)

The original model is from Baidu, and the MLX checkpoints are from Anionex. The app is released under the MIT License. [Baidu Unlimited-SVG](https://github.com/baidu/Unlimited-SVG) · [Anionex Unlimited-SVG MLX](https://github.com/Anionex/unlimited-svg-mlx) · [MIT License](LICENSE) · [Third-party notices](THIRD_PARTY_NOTICES.md)
