# Follow 移动端签名与正式打包

Android 在 Android Studio 创建并配置 keystore。iOS 在 Mac 的 Xcode 选择开发者团队，由 Xcode 管理签名证书和描述文件。先按目标选择产物。

| 目标 | 产物和安装方式 |
| --- | --- |
| Android 直接安装 | Release APK，传到手机打开，或通过 USB 用 `adb` 安装 |
| Android Google Play | Release AAB，上传 Play Console 后从测试链接或商店安装 |
| iPhone 自己开发测试 | Xcode 选已连接的 iPhone 后点 Run，可使用免费账号的 Personal Team |
| iPhone 发给指定设备 | Xcode 从 Release Archive 导出 Ad Hoc IPA，需要 Apple Developer Program，并事先登记设备 UDID |
| iPhone TestFlight 或 App Store | Xcode 上传 Release Archive 到 App Store Connect，需要 Apple Developer Program |

## 1. 准备工程

下面的终端命令从仓库根目录执行，进入 `follow/` 后，后续命令都以该目录为起点。

```sh
cd follow
fvm use
fvm flutter pub get
fvm flutter doctor -v
```

- **Flutter**：使用 [.fvmrc](../follow/.fvmrc) 指定的 SDK。Android Studio 在 **Settings → Languages & Frameworks → Flutter** 将 SDK 路径指向 `follow/.fvm/flutter_sdk`，并启用 Flutter、Dart 插件。
- **Android**：在 **Tools → SDK Manager** 安装 Android SDK Platform 36、SDK Platform-Tools、Command-line Tools (latest) 和 SDK Build-Tools。在 **SDK Tools** 勾选 **Show Package Details**，安装 **NDK (Side by side) 28.2.13676358**。Gradle JDK 在 **Settings → Build, Execution, Deployment → Build Tools → Gradle** 选择当前 Android Studio 的嵌入式 JDK。若 `flutter doctor -v` 提示未接受 Android SDK 许可，运行 `fvm flutter doctor --android-licenses`。当前项目的 Android 真机最低版本是 Android 7.0（API 24）。[Flutter Android 环境](https://docs.flutter.dev/platform-integration/android/setup) · [Android Studio 的 Gradle JDK](https://developer.android.com/build/jdks)
- **iOS**：在 Mac 安装并首次打开完整 Xcode，按提示安装 iOS 平台支持。确认 `xcodebuild -version` 可用，且 `fvm flutter doctor -v` 能识别 Xcode 和 CocoaPods。当前 [Podfile](../follow/ios/Podfile) 使用 CocoaPods，iPhone 须运行 iOS 16 或更新版本。若命令行仍指向 Command Line Tools，在 **Xcode → Settings → Locations → Command Line Tools** 选择正在使用的 Xcode，然后重跑诊断。[Flutter iOS 环境](https://docs.flutter.dev/platform-integration/ios/setup)
- **应用标识与版本**：Android 的 `applicationId` 和 iOS 的 Bundle Identifier 均为 `com.indiegeeker.follow`。更新已有应用时沿用对应渠道已发布的标识和签名。首次发布时先确认标识能在对应平台登记。[pubspec.yaml](../follow/pubspec.yaml) 的 `version: 0.1.0+1` 中，`0.1.0` 是显示版本，`1` 是构建号。上传新包前将构建号递增到高于已上传的构建，例如改为 `0.1.0+2`。

## 2. Android Studio

### 2.0 处理当前分支的 Android 构建前置问题

如果 [pubspec.yaml](../follow/pubspec.yaml) 仍声明 `file_picker: ^8.0.0`，先处理下面的依赖兼容问题再构建。该分支锁定了 `file_picker 8.3.7`，它用 API 34 编译，但其 Android 生命周期依赖要求 API 36。签名配置填对后依然会在 `:file_picker:checkReleaseAarMetadata` 失败。

1. 打开 [follow/android/build.gradle.kts](../follow/android/build.gradle.kts)。把下面的内容放到文件开头，在现有的 `allprojects` 之前。

   ```kotlin
   import com.android.build.api.variant.LibraryAndroidComponentsExtension

   plugins {
       id("com.android.application") apply false
   }
   ```

2. 在现有的 `subprojects { project.evaluationDependsOn(":app") }` 这段之前，加入下面的配置，将 `file_picker` Android 库的编译 SDK 设为 36。

   ```kotlin
   subprojects {
       if (name == "file_picker") {
           pluginManager.withPlugin("com.android.library") {
               extensions.configure<LibraryAndroidComponentsExtension> {
                   finalizeDsl { android ->
                       android.compileSdk = 36
                   }
               }
           }
       }
   }
   ```

3. 保存后重新同步 Gradle。需要清理之前失败的构建时，在 `follow/` 运行 `fvm flutter clean` 和 `fvm flutter pub get` 再构建。这个配置针对当前锁定版本。如果项目已升级 `file_picker` 并解决了 Android SDK 兼容，可以跳过这一节。[上游 SDK 兼容记录](https://github.com/vicajilau/flutter_file_picker/issues/1842)

### 2.1 首次创建签名密钥

更新已有 APK 时使用原来的签名 keystore。更新开启 Play App Signing 的应用时，使用 Play Console 已登记的上传密钥。只有首次使用新签名时才执行下面的创建步骤。[Android 应用签名指南](https://developer.android.com/studio/publish/app-signing)

1. 在 Android Studio 选择 **File → Open**，打开 `follow/android`，等待 Gradle Sync 完成。这会把原生 Android 工程和 `:app` 模块加载到 IDE。若同步报 `flutter.sdk not set in local.properties`，先回到 `follow/` 运行 `fvm flutter pub get`，确认 `android/local.properties` 的 `flutter.sdk` 指向项目使用的 Flutter SDK，再重新同步。
2. 选 **Build → Generate Signed Bundle / APK**，选 **APK** 或 **Android App Bundle** 后点 **Next**。模块选 **app**（有的版本显示 `:app`），在 keystore 路径下点 **Create new…**。此时选择 APK 或 AAB 都可以创建同一类 keystore。
3. 在新建窗口填写以下字段。

   | 字段 | 填法 |
   | --- | --- |
   | Key store path | 仓库外的绝对路径，例如 `/Users/wen/Signing/follow-release.jks`。先在 Finder 创建上级目录 |
   | Key store password / Confirm | 设置并确认 keystore 密码 |
   | Key alias | 例如 `follow-release`。后面配置时用完全相同的 alias |
   | Key password / Confirm | 设置并确认这枚密钥的密码。Android Studio 建议与 keystore 密码相同 |
   | Validity (years) | 25 年或更长 |
   | Certificate | 填好证书身份信息。至少填写一个字段，例如 **First and Last Name** 填发布者姓名，**Country Code** 使用两位国家或地区代码 |

4. 点 **OK** 后回到签名向导。确认 Finder 中已生成 `.jks`，然后点 **Cancel**，先完成下一节的项目配置。把 keystore、alias 和密码保存在自己的安全备份中。直接分发的 APK 后续覆盖安装需要沿用这枚签名密钥。[创建密钥的官方步骤](https://developer.android.com/studio/publish/app-signing#generate-key)

### 2.2 让 Follow 的 Release 构建读取密钥

在 Android Studio 的 Project 面板切到 **Project** 视图，在打开的 Android 工程根目录创建 `key.properties`。其仓库路径为 `follow/android/key.properties`，与 `settings.gradle.kts` 同级。可以复制 [key.properties.example](../follow/android/key.properties.example) 后填写。如果文件已经存在且用于发布，核对原有值即可。

```properties
storeFile=/Users/wen/Signing/follow-release.jks
storePassword=替换为你设置的_keystore_密码
keyAlias=follow-release
keyPassword=替换为你设置的_密钥密码
```

保存时使用绝对路径，属性值外面无需引号。密码若含字面反斜杠，在这个 Java Properties 文件里写成两个反斜杠 `\\`。确认四项都填了实际值，然后同步 Gradle。现有的 [build.gradle.kts](../follow/android/app/build.gradle.kts) 已将这组配置接到 `release`。向导填写的密码用于本次签名，项目在执行 Release 任务时还会独立检查这四项。仓库已忽略 `key.properties` 和 Android keystore，备份保存在仓库之外。

### 2.3 在 Android Studio 构建签名 APK 或 AAB

1. 再打开 **Build → Generate Signed Bundle / APK**。直接安装选 **APK**，上传 Google Play 选 **Android App Bundle**，然后点 **Next**。
2. 选择 **app**，用 **Choose existing…** 选同一份 keystore，填写两个密码和 alias，点 **Next**。
3. 指定输出目录，选择 **release**。构建 APK 时，如果向导提供 Signature Versions，保留或选择 **V2**。当前最低支持 API 24，V2 自 API 24 起可用。点 **Create**（部分版本显示 **Finish**），等待成功通知，再用 **Locate** 打开产物所在目录。[Android Studio 签名向导](https://developer.android.com/studio/publish/app-signing#sign-apk) · [APK 签名方案 V2](https://source.android.com/docs/security/features/apksigning/v2)
4. Android Studio 的签名向导没有填写 Flutter `--dart-define` 的字段。首次打开通过向导打出的包时，在登录页选择 **服务器地址**，输入 `https://music.indiegeeker.com:18000` 后保存。若希望新安装时预填该地址，打开 Android Studio 的 **Terminal**，如果当前在 `follow/android/`，先执行 `cd ..` 回到 `follow/`，再执行下面的打包命令。Flutter 会使用第 2.2 节的 Release 签名配置。

```sh
# 直接安装。输出 build/app/outputs/flutter-apk/app-release.apk
fvm flutter build apk --release \
  --dart-define=API_URL=https://music.indiegeeker.com:18000

# 上传 Google Play。输出在 build/app/outputs/bundle/release/
fvm flutter build appbundle --release \
  --dart-define=API_URL=https://music.indiegeeker.com:18000
```

### 2.4 安装和检查

- **直接安装 APK**：把 APK 传到 Android 手机，通过文件管理器打开。系统提示时，为当前打开 APK 的应用允许「安装未知应用」。也可在手机打开「开发者选项 → USB 调试」，连线、解锁并确认 USB 调试授权。运行 `adb devices`，设备状态显示 `device` 后执行 `adb install -r "APK 的实际路径"`。如需核对签名，用 SDK `build-tools` 目录中的 `apksigner verify --print-certs "APK 的实际路径"` 检查证书指纹。[ADB 安装](https://developer.android.com/tools/adb#move) · [apksigner](https://developer.android.com/tools/apksigner)
- **通过 Google Play 安装**：在 Play Console 创建或打开对应应用。在 **Test and release → Testing → Internal testing** 创建测试版本，按提示配置 Play App Signing 并上传 AAB。通过 **Testers** 配置测试账号，发布到内部测试轨道后复制加入链接。手机用列表内的 Google 账号打开链接，加入测试后从 Play 安装。Google Play 用应用签名密钥给分发的 APK 签名，上传 AAB 用的是上传密钥。若打算让 Play 版与站外 APK 相互覆盖，先按 Google 的流程统一应用签名密钥。[Play App Signing](https://developer.android.com/studio/publish/app-signing#app-signing-google-play) · [Play 内部测试](https://support.google.com/googleplay/android-developer/answer/9845334)
- **Gradle 无法读取签名**：`Release signing configuration is missing` 时检查 `key.properties` 的位置和四项值。提示 keystore 不存在时核对 `storeFile`，提示找不到密钥或密码错误时，用向导的 **Choose existing…** 重新选择 keystore 并核对 alias 和两个密码。
- **无法覆盖安装**：`INSTALL_FAILED_UPDATE_INCOMPATIBLE` 时通常是已有包的签名与新包不同，例如 Debug 版或使用另一枚密钥的 Play 版。要保留本机数据，使用与已装包相同签名的更新包。若只是测试且接受清除本地账号与下载数据，可在手机上卸载旧包后再安装。遇到版本降级错误则核对构建号。

## 3. Xcode

### 3.1 登录团队并选择 Bundle Identifier

1. 打开 **Xcode → Settings → Accounts**，点 **+**，登录你的 Apple Account。自己在 iPhone 上调试可选择 **Personal Team**，免费签名描述文件有效期为 7 天。Ad Hoc、TestFlight 和 App Store 选择已加入 **Apple Developer Program** 的团队。[Apple 账号与 Personal Team](https://developer.apple.com/help/account/basics/about-your-developer-account)
2. 为正式分发准备 App ID。登录 Apple Developer，进入 **Certificates, Identifiers & Profiles → Identifiers → + → App IDs → App**。填写描述，例如 `Follow Music`，选择 **Explicit**，输入 `com.indiegeeker.follow`，然后 **Continue → Register**。团队已登记该标识时，复用对应的 App ID。更新已有应用时以原 App ID 为准。[注册 App ID](https://developer.apple.com/help/account/identifiers/register-an-app-id)
3. 第一次打开工程前，在 `follow/` 先运行 [第 3.3 节的准备命令](#33-带服务器地址生成-release-archive)。Flutter 会生成 Xcode 配置、准备插件依赖，并可能在首次准备时更新 Runner 的工程和 scheme 以接入 Swift Package Manager。命令成功后执行 `open ios/Runner.xcworkspace`。在左栏点蓝色 **Runner** 工程，再在 **TARGETS** 选择 **Runner**。进入 **Signing & Capabilities**，勾选 **Automatically manage signing**，在 **Team** 选择对应团队。把 **Bundle Identifier** 设为上一步登记的 Bundle ID。若界面分 **All / Debug / Profile / Release**，在 **All** 设置后确认 **Release** 显示正确 Team 和 Bundle Identifier。自己试跑可先跳过开发者网站登记 App ID，由 Xcode 自动配置。[Flutter Xcode 签名设置](https://docs.flutter.dev/deployment/ios#review-xcode-project-settings)
4. 如果目标是 TestFlight 或 App Store，在 **App Store Connect → Apps → + → New App** 建立应用记录。选 iOS，填写应用名、主要语言和自己团队内唯一的 SKU，Bundle ID 选择同一个 App ID。已有应用直接打开原记录。仅给登记设备导出 Ad Hoc IPA 时，可跳过创建商店记录。[创建 App Store Connect 应用](https://developer.apple.com/help/app-store-connect/create-an-app-record/add-a-new-app)

### 3.2 创建证书并检查签名

- **开发签名**：连上并解锁 iPhone，接受「信任此电脑」。Xcode 顶部选择 **Runner** 和该真机。如果 Xcode 提示登记设备，选择 **Register Device**。手机在 **设置 → 隐私与安全性 → 开发者模式** 打开后按提示重启并确认。点击 **Product → Run**，Xcode 会为自动签名配置 Apple Development 证书和开发描述文件。能打开 App 即可用免费账号做自己的真机测试。[Apple 开发者模式](https://developer.apple.com/documentation/xcode/enabling-developer-mode-on-a-device)
- **分发签名**：推荐继续使用自动签名，Organizer 会在导出或上传时准备分发签名。如果需要显式创建本机证书，在 **Xcode → Settings → Accounts** 选账号和付费团队，点 **Manage Certificates… → + → Apple Distribution**。创建后可在该窗口看到证书。使用团队已有的本地证书时直接复用。如果 Xcode 显示证书的私钥不在本机，可请有权限的同事提供带私钥的受保护 `.p12`，或由团队按权限创建新证书。单独下载 `.cer` 无法补回另一台 Mac 上的私钥。[在 Xcode 管理签名证书](https://developer.apple.com/documentation/xcode/sharing-your-teams-signing-certificates)
- **描述文件**：保持 Runner 的自动签名开启。TestFlight/App Store 上传时用 App Store 分发描述文件，Ad Hoc 安装时用包含目标设备 UDID 的描述文件。若团队要求手动签名，先在 Apple Developer 的 **Profiles → + → Distribution** 按渠道创建 **App Store Connect** 或 **Ad Hoc** 描述文件，选择 App ID 和分发证书，Ad Hoc 还需勾选设备。下载后在 Runner 的 **Signing & Capabilities → Release** 关闭自动签名，通过 **Provisioning Profile → Import Profile…** 导入，确认签名证书匹配。归档后在 Organizer 选对应渠道，通过 **Manually manage signing** 选择匹配的描述文件和分发证书。[App Store 描述文件](https://developer.apple.com/help/account/provisioning-profiles/create-an-app-store-provisioning-profile) · [Ad Hoc 描述文件](https://developer.apple.com/help/account/provisioning-profiles/create-an-ad-hoc-provisioning-profile/)

### 3.3 带服务器地址生成 Release Archive

1. 如果这次是给指定 iPhone 的 Ad Hoc 包，先在 Apple Developer 的 **Certificates, Identifiers & Profiles → Devices → +** 登记每台设备的 UDID，或者从 Xcode 用自动签名登记连着的设备。UDID 可在 Xcode 的连接设备详情里复制 **Identifier**。确认设备在所属团队的 Devices 列表中处于启用状态，再导出。TestFlight 和 App Store 无需登记接收者设备。[登记 Apple 设备](https://developer.apple.com/help/account/devices/register-a-single-device)
2. 从 `follow/` 运行下面的准备命令。它生成 Xcode 会读取的配置并准备插件依赖，签名和 Archive 由下一步的 Xcode 完成。首次打开 Xcode 工程前已经运行过、之后也没有执行 Flutter Run、clean 或修改版本号，则可以直接归档。如果 Xcode 提示工程文件已从外部修改，保存自己的签名设置后关闭并重新打开 workspace。

```sh
fvm flutter build ios --release --config-only --no-codesign \
  --dart-define=API_URL=https://music.indiegeeker.com:18000
```

3. 打开 `ios/Runner.xcworkspace`，顶部 scheme 选 **Runner**，目的地选择 **Any iOS Device (arm64)** 或对应的通用 iOS 设备选项。必要时在 **Product → Scheme → Edit Scheme → Archive** 检查 **Build Configuration = Release**。然后点 **Product → Archive**。
4. 构建成功后会打开 Organizer，也可用 **Window → Organizer → Archives** 找到。选中刚生成的 Archive，核对版本、构建号、Team 和 Bundle Identifier，然后点 **Distribute App**，选择下一节的安装渠道。[Xcode Archive 和分发](https://developer.apple.com/documentation/xcode/distributing-your-app-for-beta-testing-and-releases)

### 3.4 导出、上传和安装

**方式 A：Ad Hoc，安装到已登记的 iPhone**

1. 在 Organizer 选择 **Release Testing**。如果界面通过自定义方式提供这个选项，走 **Custom → Ad Hoc**。点 **Distribute / Next**，保留自动管理签名，审核签名信息后点 **Export** 并选择目录。如果还需要指定裁剪方式，选择通用导出（无 App Thinning）以获得一个通用 IPA。
2. 连上已登记的 iPhone、解锁并信任 Mac。在 Xcode 27 打开 **Xcode → Open Developer Tool → Device Hub**，在左栏选中设备，在右侧 **Apps** 检查器点列表下方 **+**，选中导出的 `.ipa` 后点 **Open**。也可在 Apple Configurator 选中设备，点 **Actions → Add → Apps → Choose from my Mac**，选择 IPA 后确认添加。若 iPhone 提示需要开发者模式，按第 3.2 节开启。设备新增后重新导出包含该设备 UDID 的 IPA。出现无法验证或无法安装时，核对设备 UDID、描述文件有效期和应用标识。[Device Hub 入口](https://developer.apple.com/documentation/xcode/managing-your-simulated-and-physical-devices-in-device-hub) · [Device Hub 安装 App](https://developer.apple.com/documentation/xcode/managing-apps-on-devices) · [Apple Configurator 安装 App](https://support.apple.com/guide/apple-configurator-mac/add-apps-to-a-device-cad4cd08c03/mac)

**方式 B：TestFlight 或 App Store**

1. 在 Organizer 选 **App Store Connect** 或 **TestFlight & App Store**，按提示选择上传，确认团队、版本和签名后提交构建。需要让构建号和 `pubspec.yaml` 完全一致时，走 **Custom → App Store Connect → Upload**，如果界面提供 **Manage Version and Build Number**，取消勾选。准备对团队外的人测试，或者之后提交 App Store 时，选择普通上传渠道，避开 **TestFlight Internal Only**。[Xcode 上传方式](https://developer.apple.com/documentation/xcode/distributing-your-app-for-beta-testing-and-releases)
2. 在 App Store Connect 打开应用，等待构建处理完成，并按实际情况补齐页面提示的出口合规和测试信息。只做 TestFlight 测试时，到 **TestFlight** 将构建添加至内测组，或添加至外测组并按提示送审。测试者在 iPhone 安装 **TestFlight**，用邀请链接接受测试，再点安装。[TestFlight 流程](https://developer.apple.com/help/app-store-connect/test-a-beta-version/testflight-overview/)
3. 要正式上架时，到应用的 App Store 版本页面选择同一份构建，填写该页面要求的商店信息并提交 App Review。审核通过且发布后，从 App Store 安装。[选择审核构建](https://developer.apple.com/help/app-store-connect/manage-builds/choose-a-build-to-submit)

**常见 Xcode 报错**：出现 `Signing for "Runner" requires a development team` 时检查 Runner target 的 Release Team 和自动签名。出现 `No profiles for … were found` 时检查 Bundle ID 是否归当前 Team、导出方式与描述文件类型是否一致，以及 Ad Hoc 的设备是否已登记。打开项目时报 Pods 文件缺失时，先回到 `follow/` 运行第 3.3 节准备命令，再打开 `.xcworkspace`。

## 4. 真机验收

1. 从打算实际使用的渠道安装对应的 Release 包，记录版本和构建号。若已有用户要升级，再用该渠道的上一版验证覆盖安装和本地数据保留。
2. 打开登录页，检查地址为 `https://music.indiegeeker.com:18000`。已保存的地址优先于编译默认值。如果仍显示旧地址，在登录页点 **服务器地址** 保存新地址。地址填 HTTPS 域名和端口即可。
3. 用测试账号登录，加载曲库，播放一首歌并拖动进度。完全退出后重新打开，确认仍能恢复登录。能安装确认包的基本分发流程，登录和播放验证还依赖手机连接你的 HTTPS 服务。
