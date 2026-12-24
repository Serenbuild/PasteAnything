# PasteAnything

[![Release](https://img.shields.io/github/v/release/Serenbuild/PasteAnything?include_prereleases&style=flat&label=release)](https://github.com/Serenbuild/PasteAnything/releases)
[![License: MIT](https://img.shields.io/badge/license-MIT-green?style=flat)](LICENSE)
![macOS 14+](https://img.shields.io/badge/macOS-14%2B-30383c?style=flat&logo=apple&logoColor=white)
![Apple Silicon](https://img.shields.io/badge/Apple_Silicon-arm64-456a76?style=flat)
![Swift · AppKit](https://img.shields.io/badge/Swift-AppKit-e05a35?style=flat&logo=swift&logoColor=white)
![Rust · SQLite](https://img.shields.io/badge/Rust-SQLite-327b94?style=flat&logo=rust&logoColor=white)

只在菜单栏留一个剪贴板图标。按 **⌃⌥V**，输入几个字搜索，回车选中，再按 **⌘V** 粘贴。想省掉最后一步，可以在菜单中开启「选中后自动粘贴」，按系统提示授权辅助功能。

[English](README.md) · **简体中文** · [Apple Silicon 构建](https://github.com/Serenbuild/PasteAnything/actions/workflows/mac.yml)

<p align="center">
  <img src="docs/images/home-zh-CN.png" width="336" alt="PasteAnything 剪贴板面板，列出五条示例记录">
  <br>
  <sub>剪贴板面板 · 示意数据</sub>
</p>

### 开始使用

支持 macOS 14 及以上的 Apple Silicon Mac。将 DMG 里的应用拖入「应用程序」后启动。预览版使用本地签名，尚未经过 Apple 公证。若系统询问剪贴板访问权限，允许后才可记录。

启动后从下一次复制开始记录。保留原有 Maccy 数据。无需注册，无联网功能，无 Dock 图标，设置都在菜单里。

| 操作 | 方法 |
| --- | --- |
| 呼出或关闭 | ⌃⌥V，可在「唤起快捷键」中自定义 |
| 搜索 | 直接打字，支持中文片段和英文大小写匹配 |
| 选择 | ↑ ↓、滚轮或点击，⌘1 到 ⌘5 快速取用 |
| 置顶或取消 | ☆ 或 ⌘P |
| 删除一条 | ⌘⌫ |
| 关闭 | Esc |

### 自定义唤起快捷键

点击菜单栏图标，选择「唤起快捷键 → 自定义…」。直接按下新组合，例如 **⌃⇧B**，再按回车保存。按 Esc 取消，点「恢复默认」再保存可恢复 ⌃⌥V。也可以直接选择菜单里的默认项。

普通按键请搭配 ⌃、⌥、⌘ 中至少一个，可加 ⇧。F1–F20 可单独使用，部分键盘需要按住 Fn 才能发送功能键。保留系统剪切、复制、粘贴和退出。检测到冲突时保留原设置。系统或其他软件可能优先截获部分组合。升级沿用旧版已选的快捷键。录入无需输入监控权限。

### 数据和隐私

- 默认记录纯文本和文件引用，每条最多 128 个文件。保留文件原位置，忽略富文本格式。小图记录需主动开启，仅保留 PNG 原始数据，列表显示大小。
- 单条最多 512 KiB，默认最近 200 条，可选 50、200 或 1,000 条，另可置顶 25 条。内容总量上限 64 MiB，数据库文件还包含索引和空闲页。缩小保留数量会立即移除超额的未置顶记录。
- 数据保存在本机 `~/Library/Application Support/PasteAnything/`，数据库未做额外加密。应用过滤已知的敏感标记和部分密码工具。前台应用识别有局限，复制未标记的密钥等隐私信息前，建议暂停记录。清除未置顶记录不会清除系统剪贴板。
- 约每 450 毫秒检查一次变化。极快的连续复制可能只记下最后一条。

### 内存验收

「关于 PasteAnything」显示当前物理内存占用与启动以来峰值，按十进制 MB 计算。目标为进程峰值不超过 20,000,000 字节。构建包附带隔离测试报告。测试包括 100 次面板开关和 32 MiB 文本及 PNG 类型模拟数据的拒收检查，任一场景超标即阻止正式发布。功能验证通过但内存超标时，另存标有 preview 的诊断版。系统可能在返回内容大小前分配整块内存，因此单次测试无法保证在任意输入下均不超限。

编译和测试命令见 [英文说明](README.md#build-and-measure)。
