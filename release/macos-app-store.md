# Follow macOS Mac App Store 发布手册

macOS 版本通过 Mac App Store 分发，与 Android/Windows 官网分发链路分开。普通本地构建不能证明 App Sandbox、签名、收据、商店安装或升级行为。

## 当前产品边界

- 最低系统版本为 macOS 13。
- Release 启用 App Sandbox、出站网络访问和 Hardened Runtime。
- 音频与下载只使用应用容器；不请求用户选择文件、下载目录、入站网络服务、相机或麦克风权限。
- Keychain entitlement 按 `flutter_secure_storage_darwin` 要求保留，用于账号令牌；没有跨应用共享组。
- 自定义 `follow://` 链接用于服务器配置和家庭邀请。

## 提交前必须填写

- 最终 Mac App Store 名称：`TBD`
- 已由开发者账号注册的 macOS bundle ID：`TBD`
- Apple Developer Team 和 App Store 签名配置：仅保存在签名环境
- 版本与构建号：`TBD`
- 产品、隐私、支持和条款 URL：`TBD`
- 公网 HTTPS 审核服务器与账号：`TBD`
- 权利清晰的 macOS 图标、截图和演示媒体：`TBD`

任何 `TBD` 未完成时不得上传候选构建。

## 自动化预检

在 `follow/` 下运行：

```bash
fvm flutter test --no-pub test/release/macos_release_config_test.dart test/platform
fvm flutter test --no-pub
fvm flutter analyze --no-pub
git diff --check
```

确保 `pod install` 可从干净环境完成，并检查依赖锁文件没有未审查变化。依赖下载失败只证明构建环境未就绪，不证明源码失败或成功。

## 签名归档与验证

1. 在 Xcode 打开 `macos/Runner.xcworkspace`。
2. 为 Runner 设置正确 Team、已注册 bundle ID、版本和自动签名。
3. 使用 Release 配置 Archive，并在 Organizer 选择 Mac App Store 分发。
4. 检查归档签名、sandbox entitlements、Hardened Runtime、应用类别、图标和最低系统版本。
5. 生成隐私报告，核对应用清单和每个第三方 SDK 的清单/签名。
6. 上传到 App Store Connect 测试渠道并记录 commit、归档 UUID、构建号和处理结果。

不得加入 Sparkle、自更新、任意下载执行或容器外文件访问。Android/Windows 官网更新逻辑不能进入 Mac App Store 构建。

## 物理 Mac 验收

- 从商店测试渠道安装并确认 Activity Monitor 中 App Sandbox 为 Yes。
- 从容器内完成公网 HTTPS 串流、Range seek、封面和歌词读取。
- 验证离线文件位于应用容器，冷启动离线播放正常且不会进入系统备份。
- 验证媒体键、耳机、音频输出切换、睡眠/唤醒和网络切换。
- 验证 `follow://` 冷启动和已运行状态激活，不在日志中泄漏邀请令牌。
- 验证 Keychain 登录保持、退出、逐会话撤销、全部退出、换服和删除账号。
- 验证商店签名版本的升级、重新安装和卸载行为。

## 审核资料

向审核员提供公共 HTTPS 服务器、现有账号、一次性邀请和拥有权明确的演示曲目。说明本应用不访问系统音乐库或用户任意文件，只播放审核服务器上已授权的内容；同时提供应用内和商店元数据中的隐私政策入口。

## 停止发布条件

- 最终身份、政策 URL、审核凭据或内容权利仍未确定。
- App Sandbox、Keychain、深层链接或离线容器行为未经商店签名构建验证。
- Organizer/App Store Connect 报告隐私清单、SDK 签名、entitlement、图标或签名问题。
- 审核服务器不能在外部网络无额外配置完成登录、播放、离线和删号流程。
