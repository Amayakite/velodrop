# VeloDrop 性能基线

2026-12-03 在 MacBook Air（M2、24 GB、macOS 15.8.3）上测得。以下为 0.13.0 开发构建的本地样本，下载服务器运行在同一台 Mac 上。

## 浏览器点下载后，多久可以操作？

从浏览器页面触发下载开始计时，到 macOS 辅助功能接口在**前台确认窗口**中读到对应文件名和下载按钮为止。冷启动前退出 VeloDrop，热启动使用同一个进程。包含测试驱动和检查控件所需的时间。

| 浏览器 | 冷启动 | 热启动 |
| --- | ---: | ---: |
| Google Chrome 158 | 425–561 ms | 158–162 ms |
| Microsoft Edge 158 | 396–412 ms | 214–228 ms |

每个范围来自两次独立测试。Firefox 161 已跑通确认、交回原浏览器和队列交接。初次 Firefox 计时包含 WebDriver 点击后的导航等待，暂不列入延迟表。

## 下载与空闲内存

测试从终端提交一个 128 MiB 文件，使用 8 路连接上限和已知 SHA-256。每约 100 ms 采样进程 RSS。峰值取同一次采样中主程序、引擎、连接器和 CLI 的合计，浏览器和本机测试服务器另算。

| 场景 | 观测结果 |
| --- | ---: |
| 下载期间的合计 RSS 峰值，两次运行 | 86.1–87.4 MiB |
| 成品出现在下载目录至引擎退出 | 1.03–1.11 秒 |
| 下载完成、空闲 10 分钟的 RSS，两次运行 | 58.8–59.8 MiB |
| 空闲时的下载引擎、连接器和 CLI | 均已退出 |

浏览器回归测试中，macOS 的 `footprint` 在队列清空后报告主程序约 **25–28 MB**。RSS 与 physical footprint 是两种指标，跨版本比较请使用同一指标和测试脚本。

## 在自己的 Mac 上复测

先用 `Scripts/package.sh` 生成 Release 构建，再从项目根目录运行：

```sh
python3 Scripts/performance-baseline.py .dist/VeloDrop.app
Scripts/interactive/browser-dialogs.sh .dist/VeloDrop.app
```

第一项会运行约 10 分钟。第二项需要已解锁的桌面、终端的辅助功能权限、Chrome、Edge、Firefox 和 geckodriver。测试使用独立的应用副本、浏览器配置、测试文件和临时连接器。测前台耗时时，让测试窗口保持在前台。

无图形桌面时可以单独运行：

```sh
swift test
node Scripts/cli-smoke.mjs .dist/VeloDrop.app
node Scripts/recovery-smoke.mjs .dist/VeloDrop.app
bash Scripts/browser-checks.sh .dist/VeloDrop.app
```
