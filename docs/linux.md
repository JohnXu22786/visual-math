# Linux installation

Choose a build on the [releases page](https://github.com/JohnXu22786/visual-math/releases). Assets vary by release. The x64 packages target Ubuntu 24.04 or compatible systems.

| Format | How to use it | Where WebKitGTK comes from |
| --- | --- | --- |
| DEB | Open with the system package installer on a compatible Debian or Ubuntu release. | The package manager resolves the dependency. |
| Flatpak | Open the bundle with a Flatpak installer. Initial setup may download the shared GNOME 51 runtime. | The sandbox uses its own runtime. |
| ZIP | Extract the entire archive and run visual_math_example. | Reuses the host library. |
| AppImage | Allow execution in file properties and launch. | Also needs the host library for structured editing. |

## Do I need to install anything?

Check **Settings → Linux runtime**. Automatic mode uses compatible WebKitGTK 4.1 without asking. Basic preview keeps source editing and the Flutter canvases available without it. Select Automatic and Math editor to return to structured input.

When the library is missing, open **Install help**. Copy the suggested command and run it in a terminal after reviewing it. The app never executes it. Use only the matching command from the table below. Package availability depends on your distribution version. Select **Recheck** afterwards. Save and restart if needed.

## Why is there no command?

A sandboxed build, a missing package manager, or a plugin, ABI or libsoup conflict needs different help. Update the sandbox runtime or check with the application provider. Installing a second copy of the library may leave the same conflict.

**Later** dismisses the current notice. It can return on a future launch or if a recovered runtime fails again. **Don't remind me** persists until reset in Settings. On small windows and during keyboard input, open Settings directly.

# Linux 安装指南

在[发布页](https://github.com/JohnXu22786/visual-math/releases)选择当前版本提供的 x64 安装包。构建基线为 Ubuntu 24.04。

- **DEB** 适用于兼容的 Debian 和 Ubuntu 版本。用系统软件安装器打开，由包管理器处理依赖。
- **Flatpak** 通过沙盒使用共享的 GNOME 51 运行环境。首次安装可能需要联网下载。
- **ZIP** 完整解压后运行 visual_math_example。**AppImage** 在文件属性中允许执行后启动。两者都复用系统 WebKitGTK。

## 需要额外安装吗？

先查看「设置 → Linux 运行环境」。自动模式会直接使用兼容的 WebKitGTK 4.1。缺少组件时仍能编辑源码、预览公式和使用主画布。要恢复结构化输入，请选择「自动」和「数学编辑器」。

缺少系统库时，点「安装帮助」，复制匹配当前系统的命令，核对后自行在终端执行。应用不会代为安装。软件包是否可用取决于发行版版本。安装后点「重新检测」，如有需要请先保存再重启。

| Distribution / 发行版 | Command / 安装命令 |
| --- | --- |
| Debian / Ubuntu | `sudo apt install libwebkit2gtk-4.1-0` |
| Fedora | `sudo dnf install webkit2gtk4.1` |
| Arch Linux | `sudo pacman -S webkit2gtk-4.1` |

## 为什么没有命令或提示？

沙盒环境、没有匹配的包管理器、插件不兼容或 libsoup 冲突时，不会推荐系统安装命令。请更新沙盒运行环境或联系应用提供方。

「稍后」可关闭当前提示。下次启动或组件恢复后再次失效时，可能重新提示。「不再提醒」会一直保留到你在设置中重置。窗口较小或键盘打开时，可直接进入设置查看。
