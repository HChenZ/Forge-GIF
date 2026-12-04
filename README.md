# Forge GIF

Forge GIF 是一个适用于 Windows 系统的视频转 GIF 脚本。它通过 FFmpeg 的 `palettegen` / `paletteuse` 调色板流程生成 GIF，支持调整帧率、输出宽度和颜色数，也可以只转换视频中的一段。

项目包含两个文件：

- `forgegif.bat`：便于双击启动，也支持把一个或多个视频文件拖到脚本上批量转换。
- `forgegif.ps1`：转换程序本体，支持图形界面选择文件、交互式配置，或通过命令行参数自动转换。

## 环境要求

- Windows PowerShell 5.1 或更高版本
- FFmpeg（必需）；`ffprobe` 可选，用于显示源视频的分辨率、帧率和时长

## 安装 FFmpeg

### 使用 winget

在 PowerShell 或 Windows Terminal 中运行：

```powershell
winget install ffmpeg
```

安装完成后，关闭并重新打开终端，再确认 FFmpeg 可用：

```powershell
ffmpeg -version
ffprobe -version
```

如果 winget 找不到该软件包，也可以从 [gyan.dev](https://www.gyan.dev/ffmpeg/builds/) 的 FFmpeg Windows builds 下载 Windows 构建版本并解压。将包含 `ffmpeg.exe` 的 `bin` 目录加入系统或用户的 `PATH`，然后重新打开终端并运行上面的版本检查命令。

脚本会先从 `PATH` 查找 `ffmpeg.exe` 和 `ffprobe.exe`。没有安装 `ffprobe` 时仍可转换，只是不会显示源视频信息。

## 使用方法

- 下载 `forgegif-<version>.zip` 并解压。
- 双击 `forgegif.bat`，在弹出的窗口中选择视频，然后按提示设置帧率、宽度、颜色数和输出路径。
- 将一个或多个视频文件拖到 `forgegif.bat` 上，可依次转换这些视频。
- 也可以直接运行 `forgegif.ps1`；省略输入文件时会弹出选择窗口。

交互模式默认使用 24 fps、128 色，输出宽度默认是 640 px（较窄的视频会使用较小的默认宽度），高度按比例调整。输出 GIF 默认保存到源视频所在目录。转换开始前会显示参数并要求确认。

如果输出文件已存在，脚本会询问是否覆盖；选择不覆盖时会自动生成一个新文件名。若 GIF 文件过大，可优先降低帧率或宽度、减少颜色数，或缩短截取时长。

## 许可证

Copyright (C) 2026 HChenZ

本项目采用 GNU 通用公共许可证第 3 版（GPL-3.0）授权，详见 [LICENSE](LICENSE)。