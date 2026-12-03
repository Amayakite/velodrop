# VeloDrop Privacy Policy

This policy applies to the VeloDrop browser extension and macOS companion app. The extension hands eligible downloads from your browser to the companion app on the same Mac. The developer does not receive your downloads, browsing activity, or session credentials. VeloDrop contains no advertising or telemetry.

## Information used for downloads

- The extension reads download details such as the URL, filename, file size, content type, and referring page. VeloDrop uses these details to apply your takeover rules and transfer eligible jobs to the local app. It also reads browser proxy settings to determine whether the same route can be used for the file.
- The extension holds a bounded set of recent HTTP(S) request details in browser memory for about 15 seconds, such as the user agent, language, referrer, and fetch metadata headers, so VeloDrop's request for a download matches the browser's. Reusing browser session headers is off by default. Only if you enable it does that set include cookies and authorization tokens, which are used to continue the selected download. Temporary handoff files are kept in a private folder on your Mac, and the companion app removes them after processing. Session header values are excluded from download history.
- The app requests the file from the source you chose, using the applicable proxy. Session headers received from the browser are scoped to the exact download URL. The app does not forward those headers to a different URL after a redirect.

## Storage and controls

The extension remembers the most recent skipped rule category and timestamp in browser session storage. Its popup shows this for 15 minutes. That entry contains no filename or URL. A replacement-link check requests one byte and a whole-file digest from the new server without forwarding the original browser credentials.

VeloDrop saves download history and preferences locally. A download in progress can retain its full URL so the app can complete or resume it. The source shown in history omits query parameters and fragments. You can remove a download's record, or remove its record and move the downloaded file to the Trash.

In VeloDrop’s **Settings → Browsers**, you can turn off or pause takeover, turn off session header reuse, and set rules for sites and file types. VeloDrop keeps local counts of downloads you sent back to the browser and of failed downloads per site, to suggest site rules. You can turn this off in the same place. The extension popup can change the rule for the current site; the app stores it. The extension does not run in private browsing.

When the app checks for updates, it requests version information and, if you install the update, the installer from GitHub Releases. The request contains no VeloDrop download history or session headers.

If you have a privacy question or need to report a security issue, see the [project contact options](https://github.com/Amayakite/velodrop).

---

# VeloDrop 隐私政策

本政策适用于 VeloDrop 浏览器扩展和 macOS 应用。扩展会把符合条件的下载任务交给同一台 Mac 上的应用。开发者不会收到你的下载内容、浏览活动或会话凭据。VeloDrop 无广告和遥测。

## 下载使用的信息

- 扩展会读取下载地址、文件名、文件大小、内容类型和来源页面等信息，据此应用接管规则，并将符合条件的任务交给本机应用。它也会读取浏览器的代理设置，以判断能否沿用该下载的网络路径。
- 扩展会在浏览器内存中暂存约 15 秒的有限近期 HTTP(S) 请求信息，例如 User-Agent、语言、来源页和 `Sec-Fetch-*` 请求头，让 VeloDrop 的下载请求与浏览器一致。「沿用浏览器会话请求头」默认关闭，只有打开后，这些信息才会包含 Cookie 和授权令牌，并仅用于继续对应的下载。交接期间的临时文件保存在 Mac 的私有目录，应用处理后会清理。下载历史不会保存会话请求头的值。
- 应用向你选择的来源请求文件，并使用适用的代理。浏览器交给应用的会话请求头只用于对应的下载地址，发生重定向时不会被转发到另一个地址。

## 保存位置与控制

扩展会在浏览器会话存储中记录最近一次跳过接管的规则类别和时间，并在 15 分钟内显示。此记录不含文件名或网址。检查替换链接时，应用会向新服务器请求一个字节和完整文件摘要，旧请求中的浏览器凭据不会随之发送。

下载记录和偏好设置保存在本机。进行中的任务可暂存完整下载地址以便完成或续传，历史记录展示的来源地址会去掉查询参数和片段。你可以删除记录，也可以删除记录并将文件移到废纸篓。

在 VeloDrop 的「设置 → 浏览器」中，可以关闭或暂停自动接管、关闭会话请求头复用，并设置网站和文件类型规则。为了建议网站规则，VeloDrop 会在本机按网站记录你交回浏览器的次数和下载失败的次数，这项学习也可以在同一位置关闭。扩展弹窗可以修改当前网站的规则，规则由应用保存。扩展不会在隐私浏览模式下运行。

应用检查更新时会从 GitHub Releases 获取版本信息。确认安装更新后，应用也会从那里下载安装包。更新请求不包含 VeloDrop 的下载历史或会话请求头。

如有隐私问题或需要报告安全问题，请查看[项目联系方式](https://github.com/Amayakite/velodrop)。
