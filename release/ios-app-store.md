# Follow iOS / iPadOS App Store 发布手册

本文只描述可复现的发布流程。测试通过、模拟器构建或无签名编译都不能替代签名归档、TestFlight、真机和 App Store Connect 处理结果。

## 当前产品边界

- 客户端直接连接用户选择的受信任 HTTPS Follow Server。
- 账号仅能通过管理员邀请创建；客户端不提供公开注册。
- 音频来自用户有权使用的个人服务器，不提供公共曲库、销售或订阅。
- iOS/iPadOS 支持邀请二维码、后台音频、Range 串流和应用私有离线下载。
- 最低系统版本为 iOS/iPadOS 16。

## 提交前必须填写

- 最终 App Store 名称：`TBD`
- 已由开发者账号注册的 bundle ID：`TBD`（当前源码值不是所有权证明）
- Apple Developer Team：仅在 Xcode/签名环境配置，不写入公开文档
- 版本与构建号：`TBD`
- 产品网站、隐私政策、支持、条款 URL：`TBD`
- 可在公网直接访问的审核服务器与审核账号：`TBD`
- 权利清晰的应用图标、截图、演示音乐、封面和歌词：`TBD`

任何 `TBD` 未完成时不得上传候选构建。

## 自动化预检

在 `follow/` 下运行：

```bash
fvm flutter test --no-pub test/release/ios_release_config_test.dart test/platform
fvm flutter test --no-pub
fvm flutter analyze --no-pub
git diff --check
```

然后确认 CocoaPods 能从干净缓存完成安装：

```bash
cd ios
pod install
cd ..
```

若依赖下载失败，记录具体 URL 和错误，不能把未进入编译器的失败归因于产品代码。

## 签名归档

1. 在 Xcode 打开 `ios/Runner.xcworkspace`，不是 `.xcodeproj`。
2. 为 Runner 选择正确 Team、已注册 bundle ID 和自动签名。
3. 选择 Generic iOS Device，使用 Release 配置执行 Archive。
4. 在 Organizer 验证归档的版本、bundle ID、签名、图标、支持设备和 entitlements。
5. 生成并保存归档隐私报告，逐项核对应用与所有第三方 SDK。
6. 使用 Organizer 上传，或复制 `ios/ExportOptions-AppStore.plist.example` 后执行 `xcodebuild -exportArchive`。示例文件不包含 Team ID、证书或 provisioning profile。
7. 记录提交 commit、归档 UUID、构建号和处理结果。

应用级隐私清单按“发布者可能同时运营家庭/审核服务器”的保守场景声明电子邮箱、用户 ID、产品交互和其他用户内容；均与身份关联、只用于 App 功能、不用于跟踪。最终答案必须与 `release/privacy-data-map.md`、归档隐私报告和 App Store Connect 保持一致。

## TestFlight 与真机验收

至少在一台物理 iPhone 和一台物理 iPad 上验证：

- 全新安装、服务器发现、邀请二维码、登录和错误恢复。
- 串流开始、暂停、Range seek、切歌、后台、锁屏、耳机/蓝牙和系统中断。
- 离线下载、飞行模式冷启动、存储不足、中断续传和旧音频修订失效。
- 退出、撤销当前/其他会话、全部退出、换服和删除账号。
- iPad 横竖屏、键盘操作、Dynamic Type 和 VoiceOver。
- 删除账号失败时本地数据不被提前清除；最后管理员限制解释正确。

每项记录设备型号、系统版本、构建号、结果和证据。TestFlight 处理完成后确认没有隐私清单、SDK 签名、图标、entitlement 或出口合规错误。

## 审核资料

审核备注需要明确：

- 本产品是个人服务器音乐客户端，不销售或提供音乐目录。
- 审核服务器可通过公共互联网和系统信任的 HTTPS 访问，无需 VPN、局域网或证书例外。
- 提供一个现有审核账号和一个未使用、未过期的一次性邀请；分别说明测试用途。
- 说明离线下载位置、后台播放入口、删除账号入口和最后管理员限制。
- 声明演示音乐、封面和歌词的权利来源，并保留证明。

## 停止发布条件

- 任何最终身份、公开政策 URL 或审核凭据仍为 `TBD`。
- 签名归档或 App Store Connect 处理失败。
- 隐私报告与清单、商店问卷或公开政策不一致。
- 审核服务器不能从外部网络稳定完成完整生命周期。
- 演示内容权利不清、离线跨账号隔离失败或账号删除无法验证。
