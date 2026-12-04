# Unlimited SVG for Mac

[English](README.md) · [安装](#安装)

**在 Mac 上将位图转换成可编辑的 SVG。** Unlimited SVG 是百度 Unlimited-SVG 的非官方 macOS 原生应用，通过 MLX 在 Apple 芯片 Mac 上本地运行模型。模型就绪后即可离线转换图片。

![Unlimited SVG for Mac 演示，将图片转换成 SVG，并与原图并排对比](docs/assets/unlimited-svg-demo.webp)

## 安装

需要搭载 **Apple 芯片**、运行 **macOS 27 或更新版本**的 Mac，建议配备 **16 GB 统一内存**。

DMG 内的应用采用临时签名（ad hoc）。DMG 本身未签名，此版本未经 Apple 公证。

从同一发布版本下载 `UnlimitedSVG.dmg` 和 `UnlimitedSVG.dmg.sha256`，将它们放在同一目录。在终端进入该目录后运行以下命令校验。[GitHub Releases](https://github.com/chenlongapps/unlimited-svg-mac/releases)

```sh
shasum -a 256 -c UnlimitedSVG.dmg.sha256
hdiutil verify UnlimitedSVG.dmg
```

两项校验通过后，打开 DMG，将 **Unlimited SVG** 拖入「应用程序」。如果 macOS 阻止首次启动，可按 Apple 的说明在「系统设置 → 隐私与安全性」中打开应用。也可以在本机编译应用。[Apple 支持](https://support.apple.com/zh-cn/102445) · [从源码构建](#从源码构建)

## 转换第一张图片

1. 在工具栏的模型菜单中打开「管理模型…」，下载推荐的 **MLX Q8** 模型，或点击「导入…」选择已有的完整模型目录。
2. 将图片拖入窗口，按 `⌘O` 打开图片，或按 `⌘V` 粘贴图片。
3. 点击「生成 SVG」或按 `⌘↩`。应用会边生成边显示 SVG，按 `Esc` 可停止生成并保留可用的部分结果。
4. 并排对比原图和 SVG，使用同步缩放与透明网格查看细节。打开「源码」查看 SVG，按 `⌘⇧C` 复制源码，或按 `⌘S` 导出 SVG。

界面支持简体中文和英文，默认跟随系统语言。

## 模型与生成模式

| 模型 | 下载大小 | 建议统一内存 |
| --- | ---: | ---: |
| MLX Q8（推荐） | 3.57 GB | 16 GB |
| MLX BF16 | 6.68 GB | 16 GB |

下载来源设为「自动」时，应用会优先尝试 Hugging Face，失败时切换到 ModelScope。下载支持断点续传和 SHA-256 校验。导入的模型保留在原目录。默认数据目录为 `~/Library/Application Support/UnlimitedSVG/`，可在设置中更改后续下载的存放位置。[模型清单](UnlimitedSVG/Resources/Models.json)

- **自适应**是默认模式，检测到重复生成时可回退并重试。
- **快速**只运行一轮生成。
- **精细（实验性）**会评估 SVG 渲染结果并尝试局部修复，仅保留能让结果更接近原图的改动。

## 从源码构建

需要 **Xcode 27** 和 **Metal Toolchain**。在仓库根目录运行以下命令。

```sh
scripts/test.sh
scripts/build-app.sh
scripts/package-dmg.sh
```

构建产物为 `dist/UnlimitedSVG.app` 和 `dist/UnlimitedSVG.dmg`，可用于本地测试。[构建、GPU 测试与发布签名](docs/build-release.md)

## 技术实现与致谢

应用使用 SwiftUI 构建界面，通过 MLX Swift 和 Metal 运行推理，并用 WebKit 预览 SVG。[推理架构](docs/inference.md) · [验证与性能测试](docs/validation.md)

原始模型由百度发布，MLX 模型权重由 Anionex 提供。应用采用 MIT 许可证。[百度 Unlimited-SVG](https://github.com/baidu/Unlimited-SVG) · [Anionex Unlimited-SVG MLX](https://github.com/Anionex/unlimited-svg-mlx) · [MIT 许可证](LICENSE) · [第三方声明](THIRD_PARTY_NOTICES.md)
