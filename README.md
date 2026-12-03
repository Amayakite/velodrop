# VeloDrop

[English](README.en.md) · 简体中文

VeloDrop 是一款原生 macOS 下载管理器。浏览器里点下的文件、拖进窗口的链接、终端提交的任务都会进入同一个下载库。大文件可以分段下载、暂停续传，也可以排到今晚再下。

**[下载最新 DMG](https://github.com/Amayakite/velodrop/releases/latest)** · [使用指南](docs/GUIDE.zh-CN.md) · [版本记录](CHANGELOG.md)

![VeloDrop 0.12.0 深色下载库，左侧按状态分类，列表显示文件大小和暂停任务的进度](docs/images/download-library.jpg)

## 第一次下载

1. **安装。** 在最新 Release 的 Assets 中下载 DMG，打开并双击 **Install VeloDrop**。预编译包适用于 Apple 芯片、macOS 14 或更新版本，采用 ad-hoc 签名，尚未经过 Apple 公证。
2. **添加链接。** 打开 VeloDrop，按 **⌘N** 粘贴 HTTP(S) 链接，每行一个。选好保存位置后开始下载。
3. **连接浏览器（可选）。** 在「设置 → 浏览器」选择 Chrome、Edge、Brave、Vivaldi 或 Firefox，按提示载入扩展，再点「测试下载」。[各浏览器的安装步骤](docs/GUIDE.zh-CN.md#快速开始)

## 下载时可以做什么

从 0.13 起，断网的任务会显示「等待网络」，联网后自动继续。下载镜像或安装包时，可以在新建任务或浏览器确认窗中填写发布方提供的 SHA-256，完成后在详情里查看校验结果。[下载恢复与校验](docs/GUIDE.zh-CN.md#下载恢复与校验) · [性能实测](docs/PERFORMANCE.md)

| 场景 | 操作 |
| --- | --- |
| 有些网站需要登录，想继续用浏览器下载 | 在确认窗口把本次任务交还浏览器，或为这个网站设一条长期规则。 |
| 大文件要下很久 | 在进度窗口查看速度、剩余时间和实际连接数，按需调整每个文件的连接上限（1–16）。续传需要服务器支持。 |
| 下载占满带宽 | 按 ⇧⌘T 临时限速，或把排队的任务拖到合适的位置、设为定时开始。 |
| 想找到上周的文件 | 按 ⌘F 搜索，或按日期和文件类型筛选。空格快速查看，⌥⌘R 在访达中显示。 |
| 下载目录要清理 | 多选后移出列表或移到废纸篓，按 ⌘Z 撤销。 |

**从终端开始。** 在「设置 → 通用 → 终端」安装命令并启用短命令 `vd`。例如，下面的命令会直接创建任务并打开下载窗口。将示例地址换成文件的下载链接。

```sh
vd --connections 8 --dir ./packages 'https://example.com/archive.zip'
```

[查看后台模式和退出码](docs/GUIDE.zh-CN.md#终端命令) · [快捷键与手势](docs/GUIDE.zh-CN.md#进阶使用) · [隐私政策](docs/PRIVACY.md) · [从源码构建](docs/GUIDE.zh-CN.md#从源码构建)
