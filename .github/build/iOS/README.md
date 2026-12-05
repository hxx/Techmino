# iOS 打包

`.github/build/iOS` 保存 iOS 打包所需的补丁、图标和本地打包脚本。App Store 的 CI job 已被移除(`ad0b73ff`),这里保留一条可在 macOS 上复现的打包路径。

## 用法

```sh
# 打一个可上真机的 development 包(需要 Apple 开发者账号的 Team ID)
TEAM_ID=XXXXXXXXXX .github/build/iOS/build.sh

# 不带 Team ID 时只产出一个未签名 archive,用于验证编译是否通过
.github/build/iOS/build.sh
```

产物:

| 路径 | 说明 |
| --- | --- |
| `build/ios/Techmino.xcarchive` | 归档产物,signed 或 unsigned |
| `build/ios/ipa/Techmino.ipa` | 仅在设置了 `TEAM_ID` 时生成 |
| `build/ios/archive.log` | `xcodebuild` 完整日志 |

装到已注册设备:

```sh
xcrun devicectl device install app --device <udid> \
	build/ios/Techmino.xcarchive/Products/Applications/Techmino.app
```

## 可配置项

| 变量 | 默认值 | 说明 |
| --- | --- | --- |
| `LOVE_REF` | `11.5` | LÖVE 源码 ref |
| `APPLE_DEPS_REF` | `402eed6…` | `love2d/love-apple-dependencies` commit |
| `COLD_CLEAR_TAG` | `11.5` | ColdClear 包装库 release |
| `BUNDLE_ID` | `org.26f-studio.techmino` | |
| `APP_NAME` | `Techmino` | |
| `TEAM_ID` | 空 | 空 = 未签名 |
| `ICON_SET` | `release` | `dev` / `release` |
| `MIN_IOS` | `12.0` | 低于 12.0 的部署目标 Xcode 26 已不支持 |
| `EXPORT_METHOD` | `debugging` | Xcode 26 已把 `development` 改名为 `debugging` |

## 脚本做了什么

1. 浅克隆 LÖVE `$LOVE_REF`,打 `love.patch`;
2. 下载 `love-apple-dependencies` 与 ColdClear 静态库;
3. 按 CI 的文件清单打 `game.love`;
4. 由 `.github/build/iOS/$ICON_SET/icon/*.png` 生成完整 `iOS AppIcon.appiconset`;
5. 改 Xcode 工程的部署目标、bundle id、名称、版本、签名;
6. 把 `game.love` 加进 Resources,把两个 ColdClear `.a` 链接进 `love-ios`;
7. `xcodebuild archive`,可选 `-exportArchive` 出 ipa。

## 几个必须知道的坑

- **`love.patch` 是针对 LÖVE 11.5 的**。旧 CI 用的 `love-actions-ios@v1` 把 LÖVE 固定在 `c35356c`(运行时 11.4),与 `conf.lua` 声明的 `t.version="11.5"` 不一致,启动会打印版本不匹配警告。补丁对 11.5 可直接 `git apply`;对 11.4-era 的 commit 会因 `src/love.cpp` 注释改写而失败,脚本会自动退回 `patch --fuzz=3`。
- **ColdClear 必须链接** `libCCloader.a` / `libcold_clear.a`,否则报 `Undefined symbols: _luaopen_CCloader`。
- **`luaopen_CCloader` 必须登记成 `package.preload` loader**:ColdClear 包装库的 `luaopen_CCloader` 只返回模块表,不会自己写 `package.preload` / `package.loaded`。只是裸调一次的话,游戏里 AI 模式会弹 `Cannot load CCloader: module 'CCloader' not found`(iOS 上一直存在这个问题)。
- **Xcode 工程改动先 `sed` 再 `node`**:npm 的 `xcode` 包在较新版本里会静默丢弃 target 级别的 build setting 更新,脚本因此在文本层改 build settings,只用它在结构层加资源/静态库,并在之后 `grep` 校验。
- **图标集要整目录生成**:LÖVE 11.4 与 11.5 的 appiconset 文件名完全不同(`icon_20x20@2x.png` vs `icon-29pt@2x.png`),而且 11.5 自带 `Contents.json` 里 20x20 槽位没有 `filename`。脚本用仓库里的 PNG 生成 `Contents.json`,两个版本都能用。
- **`CFBundleVersion` 写在源 plist 里**,archive 之后再改会破坏签名。

## 限制

- 只出 arm64 真机包,不支持模拟器。
- App Store / TestFlight 上传需要付费团队、`Apple Distribution` 证书与 App Store Connect 凭据,脚本不包含上传步骤。
- 免费个人团队的 provisioning profile 只有 7 天有效期,过期后重跑脚本并重装即可;覆盖安装不会清除游戏存档。

## 排查

- `The request to open … was denied … Locked`:设备锁屏时 `devicectl` 无法启动 App,解锁后重试(安装本身不需要解锁)。
- `The request to open … was denied … Unauthorized`:profile 里没有这台设备的 UDID,用 `TEAM_ID=…` 重新跑一遍让 Xcode 重新签发。
- archive 成功但装完闪退:先看 `build/ios/archive.log` 里有没有 `game.love` 相关的拷贝步骤,再确认 `.app` 里存在 `game.love`(脚本会主动校验)。
