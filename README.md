# Kirara

一套 Dart/Flutter 代码覆盖 **Windows (.exe) / Android (.apk) / iOS (.app)** 的 X（Twitter）推文媒体下载工具。
给定公开推文链接 → 解析原图与最高码率 MP4（含 GIF）→ 直连 twimg CDN 下载到本地。

> 名字取自《明日方舟》干员**绮良（Kirara）**的紫色小章鱼气质。包名已彻底改为 `com.kirara.downloader`（Android applicationId / iOS Bundle ID），与旧版 XMedia Downloader 是两个独立应用，**升级需先卸载旧版再装新版**。

- **不登录、不爬时间线、不抓用户历史、不发帖**：只走「单条/多条 status URL → 媒体」这一条路径。
- **解析层**：并发请求 `api.fxtwitter.com/i/status/{id}`（v1）、`/2/status/{id}`（v2）与 `api.vxtwitter.com/i/status/{id}`，先返回可用结果者胜出，不依赖 yt-dlp / Nitter / 浏览器自动化。
- **下载层**：`http` 流式下载 `pbs.twimg.com` / `video.twimg.com`，带进度、并发、重试、0 字节/HTML 错误页校验。
- **解析预览**：解析完成后按推文展示缩略图（图片 small 变体 / 视频封面），可逐张勾选或一键全选，只下载选中的媒体。
- **下载历史**：每次下载成功按推文记录文件、保存目录与时间（`history.json`，最多 300 条），历史页可复制链接、再次解析、删除单条或清空。
- **下载任务页**：下载进度独立于输入框保存——右上角「下载任务」随时查看每个文件的已下载大小/百分比、总体进度与失败原因，支持取消下载、清除已结束列表；下载过程中点「清空」只清输入框与解析预览，不会让进度消失。

---

## 1. 项目结构

```
Kirara/
├── lib/
│   ├── core/                       # 纯 Dart 核心，Flutter UI 与 CLI 共用
│   │   ├── url_parser.dart         # 各种 X/Twitter URL → status ID
│   │   ├── models.dart             # 领域模型与任务状态
│   │   ├── media_selector.dart     # 原图 ?name=orig / 最高 bitrate mp4 选择
│   │   ├── fxtwitter_client.dart   # 解析客户端（v1/v2/vx 并发竞速 + 超时放弃）
│   │   ├── download_manager.dart   # 流式下载队列、进度、校验、host 重写
│   │   ├── download_history.dart   # 下载历史模型与 history.json 持久化
│   │   ├── app_config.dart         # 编译期注入：GITHUB_REPO / APP_VERSION / UPDATE_API_BASE
│   │   ├── update_checker.dart     # GitHub Releases 更新检查与版本号比较
│   │   └── update_installer.dart   # 更新包（APK）流式下载与校验
│   ├── services/platform_storage.dart  # 各端默认目录与目录选择
│   ├── services/platform_system.dart   # 打开外部链接 / 调起 Android 安装器
│   ├── ui/home_page.dart           # 批量输入 / 解析预览勾选 / 下载进度 UI
│   ├── ui/history_page.dart        # 下载历史页（复制链接 / 再次解析 / 删除 / 清空）
│   ├── ui/task_board.dart          # 下载任务看板（独立进度状态、节流通知、取消/清空）
│   ├── ui/tasks_page.dart          # 下载任务页 + 进度总览/任务行组件（首页复用）
│   ├── ui/update_dialog.dart       # 检查更新 / 新版本下载弹窗
│   ├── app.dart / main.dart        # Flutter 入口
│   └── ...
├── bin/
│   ├── kirara_cli.dart             # Windows 最小可运行 Demo（可编译为单文件 exe）
│   └── mock_cdn_server.dart        # 本地 Mock CDN（离线联调用）
├── test/                           # 单元测试 + 端到端离线集成测试
├── windows/  android/  ios/        # 各平台原生工程壳（flutter create 生成）
└── README.md
```

---

## 2. 依赖列表

| 依赖 | 版本约束 | 用途 |
|---|---|---|
| Flutter SDK | `>=3.47.0`（实测 3.50.4 / Dart 3.14.4） | 跨平台 UI 与构建工具链 |
| `material_ui` | `^1.14.0` | Flutter 3.47+ 拆分出的 Material 组件库 |
| `http` | `^1.7.0` | API 请求与媒体流式下载 |
| `path` | `^1.9.1` | 跨平台路径拼接 |
| `path_provider` | `^2.1.7` | 各端默认下载目录 |
| `file_picker` | `^13.6.3` | Windows/Android 目录选择 |
| `test` | `^1.25.0` (dev) | 纯 Dart 单元与集成测试 |
| `flutter_lints` | `^6.0.0` (dev) | 静态分析规则 |
| `flutter_test` | SDK (dev) | Flutter Widget smoke test |

> `dependency_overrides` 中将 `path_provider_android` 锁定为 `2.2.23`：2.3.x 引入了 `jni`/`jni_flutter` 原生插件，会显著抬高 Android 构建门槛；本应用无原生 C++ 代码，无需 JNI。

原生构建额外要求：
- **Windows**：Visual Studio 2022 +「使用 C++ 的桌面开发」工作负载（提供 MSVC 与 Win32 头/库）；CMake 3.x；PowerShell。若不安装 VS，可直接使用纯 Dart CLI Demo 生成独立 `.exe`。
- **Android**：JDK 17+、Android SDK（`platform-tools`、`platforms;android-35/36`、`build-tools;36.0.0`、`ndk;28.2.13676358`、`cmake;3.22.1`）、Gradle 9.5（首次构建自动下载）。
- **iOS**：macOS + Xcode 15+ + CocoaPods（仅能在 macOS 上构建与签名）。

---

## 3. 环境搭建

```bash
# 1) 安装 Flutter（国内可用镜像）
# 解压 flutter_windows_<version>-stable.zip 到例如 C:\src\flutter
# 将 C:\src\flutter\bin 加入 PATH
flutter doctor -v

# 2) 拉取 Dart/Flutter 依赖（国内网络可指定 pub 镜像）
flutter pub get
# 或：PUB_HOSTED_URL=https://pub.flutter-io.cn flutter pub get

# 3) 静态分析与测试
flutter analyze
flutter test
```

`flutter doctor` 中只需保证 **Flutter / Dart / Android toolchain / Visual Studio** 与目标平台匹配即可，其余平台报错可忽略。

---

## 4. 构建与运行

### 4.1 Windows 桌面 GUI（.exe）

```bash
flutter run -d windows                       # 调试运行
flutter build windows --release              # 产物：build\windows\x64\runner\Release\kirara.exe
```

> 若需单文件分发，可对 Release 目录用 Inno Setup / WiX 打包安装器；该目录已包含 `flutter_windows.dll`、`data\` 与原生资源，不能直接只拷贝 exe。

### 4.2 Windows 最小可运行 CLI Demo（无需 Visual Studio）

核心逻辑是纯 Dart，可直接编译为**单个独立 exe**，适合快速验收解析与下载链路：

```bash
# Dart 3.14+（含 build hooks 支持）
dart build cli -t bin/kirara_cli.dart -o build/cli
# 产物：build\cli\bundle\bin\kirara_cli.exe

build\cli\bundle\bin\kirara_cli.exe "https://x.com/NASA/status/2094024294988701975" -d ./downloads
build\cli\bundle\bin\kirara_cli.exe -u "https://x.com/NASA/status/2138009661886365950" -d ./downloads --json
build\cli\bundle\bin\kirara_cli.exe -f urls.txt -d ./downloads -c 3
```

> 旧版 Dart（`dart compile exe` 不支持 build hooks）可单独用不含 `file_picker` 的最小 pubspec 编译 CLI，或升级到 Dart 3.14+。

CLI 支持 `--api-base`、`--host-map HOST=http://host:port`（本地代理/测试）、`--dry-run`。

### 4.3 Android（.apk / .aab）

```bash
flutter doctor --android-licenses
flutter build apk --release                  # 产物：build\app\outputs\flutter-apk\app-release.apk
flutter build appbundle --release            # Google Play 上传用 .aab
```

安装：
```bash
adb install -r build\app\outputs\flutter-apk\app-release.apk
```

> **Android 保存目录机制（分区存储）**：Android 10+ 不能用 `File` 直接往 `/storage/emulated/0/Download` 等公共目录写文件，因此：
> - 下载先落到 App 专属外部目录 `Android/data/<包名>/files/staging`（免任何存储权限）；
> - 默认目标「下载/Kirara」由原生 `MediaStore` 写入（`MainActivity.kt` 的 `saveToDownloads`）；
> - 点「选择」调起系统文件夹选择器（`ACTION_OPEN_DOCUMENT_TREE`），用户可选任意文件夹，授权后由 `DocumentsContract` 写入（`exportToTree`），授权 URI 持久化到 `selected_tree.txt`，重启 App 后仍生效；
> - 导出成功后自动删除暂存文件，避免双份占用；失败则在状态栏逐个列出文件名与原因。

### 4.4 iOS（.app / .ipa）

**仅限 macOS + Xcode 构建**，Windows 环境下无法生成 iOS 安装包：

```bash
cd ios && pod install && cd ..
flutter build ios --release --no-codesign    # 产物：build/ios/iphoneos/Runner.app（未签名，仅模拟器/越狱设备）
# 真机分发需 Apple Developer 账号、Bundle ID 与签名证书：
flutter build ipa --release --export-options-plist=ios/ExportOptions.plist
```

**iOS 分发限制与替代方案**：
1. 无 Apple 开发者账号 → 只能 `flutter build ios --no-codesign` 后用 `xcodebuild -configuration Debug -sdk iphonesimulator` 在模拟器运行，或 `flutter install` 安装到已信任的开发机（需免费 Apple ID 个人签名，7 天有效期）。
2. App Store 上架 → 因涉及下载用户生成内容，通常需遵守 Guideline 5.2.3 / 4.2 并提供内容过滤与举报机制；本工具仅下载不分发，建议先以 **TestFlight 内测** 或 **Ad Hoc 分发** 验证。
3. 不想维护原生 iOS 包 → 用 Flutter Web 构建 PWA（`flutter build web`），在 iOS Safari 中「添加到主屏幕」；或由 CLI 作为本地服务 + 浏览器前端使用。
4. iOS 沙盒无法直接写系统「文件」App 任意目录：文件默认写入 App 文档目录，可通过 `share_plus` 调起系统分享面板导出（扩展点）。

---

### 4.5 批量输入的链接切分规则

App 首页「粘贴推文链接」输入框与 CLI 的 `-u/-f` 共用 `TweetUrlParser.extractAll`，按以下顺序切分：

1. 先按空白（空格 / 换行 / Tab）切词；
2. 每个词内部再按「下一个 URL 起点」切分，因此**多条链接完全黏连、中间没有换行或空格也能逐条识别**：
   `https://x.com/a/status/111/video/1?s=19https://x.com/b/status/222/video/1?s=19` → 2 条；
3. 自动清理结尾的中文标点（`，`、`。`、`）`）与 `#`/`?` 参数，支持 `/video/1`、`/photo/1` 等子路径；
4. 只接受受支持域名（x.com / twitter.com / fxtwitter.com 等）或纯数字推文 ID，按出现顺序去重。

输入框下方会实时显示「已识别 N 条推文」，若有多条链接指向同一条推文（如 `/video/1` 与 `/video/2`）会合并并提示「另有 M 条重复链接已合并」。

### 4.6 解析速度与容错（并发竞速）

FxTwitter 对敏感/受限推文会间歇性返回 `404 NOT_FOUND` 或 v2 `tombstone`，且单次响应实测常在 3~4s。旧版按「v1 → v2 → 重试 → vx」串行等待，单条最坏要 10s 以上。现改为**并发竞速**，谁先返回可用结果就用谁：

| 优先级 | 源 | 说明 |
|---|---|---|
| 并行 | FxTwitter v1 `/i/status/{id}` | 字段最全（含全部码率 `formats`） |
| 并行 | FxTwitter v2 `/2/status/{id}` | 字段为 `variants`，部分推文仅 v2 可取 |
| 并行 | vxtwitter `api.vxtwitter.com/i/status/{id}` | 实测响应 <1s，其直链与 FxTwitter 最高码率档位**完全一致**；空媒体结果不抢跑 |

- 单请求超时 8s（`FxTwitterClient.requestTimeout` 可配置），超时即放弃该源，不拖累其它源。
- 三路全失败后间隔 250ms 再补一轮 FxTwitter v1+v2（应对间歇性 tombstone），仍失败才抛错。
- App 端多条推文还会**并发解析**（最多 4 条同时进行），完成一条就按输入顺序展示一条；结果栏显示总耗时。
- 解析失败时状态栏逐条列出失败的推文 ID 与各源的精简报错，方便判断是链接失效还是上游临时故障。

实测：4 条公开推文（含 1 条 FxTwitter 间歇 404 的推文）从 **32.7s 降到 2.0s**。

---

## 5. 验收样例（公开推文，实测可解析）

| 类型 | 链接 | 预期结果 |
|---|---|---|
| 视频（多码率，最高 4K 25.1 Mbps） | `https://x.com/NASA/status/2094024294988701975` | 1 个 `.mp4`，`3840x2160` 最高码率档位，体积 > 0 |
| 原图（多图/单图） | `https://x.com/NASA/status/2138009661886365950` | `.jpg`，URL 含 `?name=orig`，体积 > 0 |

> 说明：X 平台本身不允许同一条推文同时混发「图片 + 视频」，因此验收按上方两条链接分别覆盖图片与视频；GIF 在 X 上以无音轨循环 MP4 存储，同样按最高码率 MP4 下载。

离线端到端验收（无需外网/代理）：

```bash
flutter test
```

测试包含：
- 真实 FxTwitter v1 响应 fixture 解析（图片 + 视频）
- 最高码率档位选择、跳过 `.m3u8`
- `?name=orig` 原图参数补全
- 本地 Mock CDN 流式下载、进度回调、落盘字节数校验
- 0 字节 / HTML 错误页拦截，确保不会生成空文件
- FxTwitter v1 404 → v2 成功、双端点 404 重试、vxtwitter 兜底解析（视频 / 原图参数）
- 三路并发竞速（vx 先返回不等慢的 FxTwitter）、单源超时放弃、vx 空媒体不抢跑

---

## 5.1 本机实测验证结果（Flutter 3.50.4 / Dart 3.14.4 / Windows 11）

| 项目 | 结果 |
|---|---|
| `flutter analyze` | No issues found |
| `flutter test` | 24/24 通过（含本地 HTTP Mock CDN 端到端字节校验、并发竞速/超时/回退） |
| Windows CLI 可执行文件 | `build/cli/bundle/bin/kirara_cli.exe`（6.8 MB，用 `dart build cli` 生成） |
| Android 安装包 | `build/app/outputs/flutter-apk/app-release.apk`（46.4 MB，已用 `aapt` 校验包名与 INTERNET 权限） |
| 真实 FxTwitter API 解析 | `--dry-run` 实测两条 NASA 公开推文，选出 4K 25.1 Mbps MP4 与 `?name=orig` 原图 |
| 全链路下载 Demo | CLI + 本地 Mock CDN 下载 3 个文件，均为非 0 字节，进度回调正常 |
| Windows GUI `.exe` | 需 Visual Studio 2022「使用 C++ 的桌面开发」工作负载，当前构建机未安装该工作负载，故未产出 GUI exe；安装后执行 `flutter build windows --release` 即可生成 |
| iOS `.ipa` | 当前构建机为 Windows，无法安装 Xcode / 签名，故未产出；见 4.4 节替代方案 |

> 本沙箱网络代理屏蔽了 `pbs.twimg.com` / `video.twimg.com` 的 CONNECT 隧道，因此真实 CDN 的最后一步字节下载无法在沙箱内实测；已用本地流式 Mock CDN 对下载引擎做了完整字节级验证，代码在常规网络环境下直接访问 twimg CDN 无需任何额外配置。

---

## 6. 已知限制

1. **仅公开推文**：私有账号、被删除/受限推文返回 `401 PRIVATE_TWEET` / `404 NOT_FOUND`，不提供 Cookie 登录绕过。
2. **不下载引用推文/时间线**：`quote` 中的媒体默认不抓取；不提供批量抓取用户历史媒体。
3. **外部链接媒体**：YouTube 等 `media.external` 无 twimg 直链，自动跳过。
4. **FxTwitter 公开 API 可用性**：作为第三方公共服务，可能限流或临时不可用（官方标称 1000 req/min/IP）；生产环境建议支持自托管 FxEmbed 实例并通过 `--api-base` 切换。
5. **网络环境**：部分企业/地区网络会屏蔽 `twimg.com` CDN；此时 API 可解析但下载会失败，工具会明确报错并保留 0 字节防护，可配置系统代理或 `--host-map` 转发。
6. **视频最高码率体积**：4K 档位可达数十 MB，移动端请注意流量。
7. **iOS 打包**：Windows/Linux 无法生成 iOS 安装包，需 macOS；未签名包无法直接上架。
8. **GIF 格式**：X 将 GIF 转为 MP4，下载结果为 `.mp4` 而非 `.gif`（体积更小、画质一致）。

---

## 7. 后续可扩展点

- [ ] 质量选择器：列出 `variants` 全部档位供用户手动选择（最高码率 / 720p / 省流量）
- [ ] 已下载去重：按 `tweetId + mediaId` 落库，解析预览中标注并跳过已下载文件（当前仅标记「已下载」与列出历史）
- [ ] 引用推文媒体开关（显式 opt-in，仍限定单条链接范围）
- [ ] 自定义 FxTwitter 实例地址持久化（UI 设置项）与可选 Bearer Token 增强
- [ ] Android 媒体库扫描广播 + iOS `share_plus` 导出到「文件」App
- [ ] Windows 资源管理器右键菜单集成 / 开机拖放链接
- [ ] 文件名模板（作者 / 日期 / 推文 ID）与子目录规则配置
- [ ] 断点续传（Range 请求）与下载速度显示

---

## 8. 上传到 GitHub 与版本更新（应用内更新）

应用内置「检查更新」：启动时静默请求 GitHub Releases 最新版本，有新版本时页面顶部出现提示条，右上角也有手动检查按钮。
发现新版后可一键下载并调起系统安装器（Android），其他平台打开发布页由浏览器下载。

### 8.1 首次把项目上传到 GitHub

1. 在 GitHub 右上角 **New repository** 新建空仓库（例如 `Kirara`，不要勾选 Initialize with README / .gitignore）。
2. 在项目根目录执行（把 `<你的用户名>` 换成你的 GitHub 账号）：

```bash
git init -b main
git add -A
git commit -m "feat: Kirara 首个版本（Windows/Android，内置应用内更新）"
git remote add origin https://github.com/<你的用户名>/Kirara.git
git push -u origin main
```

> 推送时会要求登录 GitHub：HTTPS 方式用 **Personal Access Token**（Settings → Developer settings → Personal access tokens，勾选 `repo`）作为密码；或配置 SSH key 后用 `git@github.com:<你的用户名>/Kirara.git`。

3. 打开仓库 **Settings → Actions → General → Workflow permissions**，选择 **Read and write permissions** 并保存（Release 上传附件需要）。

### 8.2 发布新版本（推荐：自动构建 + 自动发布）

版本号规则：`pubspec.yaml` 的 `version` 决定 Android 内部 `versionCode`（`+` 后面的数字必须递增），Git tag 必须写成 `vX.Y.Z` 且与 `version` 的 `X.Y.Z` 一致。

```bash
# 1) 修改 pubspec.yaml，例如：version: 1.1.0+2
# 2) 提交并打 tag
git add -A
git commit -m "release: v1.1.0"
git tag v1.1.0
git push origin main --tags
```

推送 tag 后 `.github/workflows/release.yml` 会自动：
- 跑 `flutter analyze` 与 `flutter test`；
- 用 `--dart-define=GITHUB_REPO=<owner>/<repo> --dart-define=APP_VERSION=1.1.0` 构建 Release APK；
- 创建 GitHub Release 并上传 `Kirara-Android-v1.1.0.apk`；
- 同时尝试构建 Windows 版并上传 `Kirara-Windows-v1.1.0.zip`（该 job 失败不影响 APK 发布）。
- 发布后可在 Releases 页面编辑该版本的说明文字（App 更新弹窗展示的「更新内容」就是 Release 的正文 body）。

也可以在 GitHub 网页 **Releases → Draft a new release** 手动上传本地构建的 APK（`flutter build apk --release --dart-define=GITHUB_REPO=<owner>/<repo> --dart-define=APP_VERSION=1.1.0`），tag 同样用 `vX.Y.Z`。

### 8.3 应用内更新流程

1. `AppConfig` 读取编译期注入的 `GITHUB_REPO`、`APP_VERSION`、`UPDATE_API_BASE`；`GITHUB_REPO` 为空时更新功能自动关闭（本地开发 `flutter run` 不受影响）。
2. App 启动后静默请求 `GET <UPDATE_API_BASE>/repos/<owner>/<repo>/releases/latest`（8 秒超时，失败不打扰）。
3. 用语义化版本比较 `tag_name` 与当前版本，只有更高才提示；页面顶部提示条 + 弹窗展示版本号、发布时间和 Release 说明。
4. Android 点「立即更新」：下载 APK 到应用缓存目录（`.part` 流式写入 + 0 字节/HTML/截断校验 + 进度条）→ 通过 `FileProvider` 调起系统安装器 → 覆盖安装。首次会跳转系统设置要求允许「安装未知应用」，返回后再点「重试」即可。
5. Windows / iOS 点「前往下载」：用系统浏览器打开发布页。

### 8.4 注意事项

- **网络受限**：GitHub API / Release 下载在部分网络下可能无法直连；可用 `--dart-define=UPDATE_API_BASE=https://你的反代域名` 指向中转服务，或让用户手动打开发布页下载安装包。检查更新失败不会影响媒体下载功能。
- **匿名 API 限额**：GitHub 未登录接口每 IP 每小时 60 次，个人使用足够；仓库需为公开才可不带 Token 访问。
- **签名**：当前 Android Release 使用 debug 签名（见 `android/app/build.gradle.kts`），便于直接安装；若要长期维护，请在本地生成 keystore 并通过 GitHub Secrets 注入签名配置，否则更换构建环境后可能无法覆盖安装。
- **版本展示**：界面顶部显示 `v<APP_VERSION>`，发布新版本时务必让 tag、pubspec 版本与 `APP_VERSION` 一致（自动工作流已处理）。
