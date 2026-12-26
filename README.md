<p align="center"><img src="Resources/icon.png" width="104" alt="KeyFill"></p>
<h1 align="center">KeyFill</h1>
<p align="center">用妙控键盘的锁屏键，在部分 macOS 授权窗口填入本机密码。</p>

KeyFill 是一款实验性的 macOS 菜单栏工具，适用于没有 Touch ID 的特定型号妙控键盘。平时显示跟随系统深浅模式的单色「·K」图标。识别到支持的密码框后，菜单栏图标变为「填入」。短按并松开锁屏键发送六位数字，按住约 0.6 秒请求锁屏。程序不发送回车。

> [!WARNING]
> **锁屏键无法验证操作者的身份。** 任何能操作已解锁 Mac 的人都可能借此批准管理员请求或打开密码库。映射生效时 F18 也能触发。只在理解风险、设备由自己独占时考虑使用。共享电脑、公共场所和受管理的工作设备不建议使用。若你使用更长的密码，请保留原密码，不要为使用本工具改成六位数字。

## 下载安装

[下载 KeyFill 1.0.1 通用安装包（DMG）](https://github.com/mjn-web/KeyFill/releases/download/v1.0.1/KeyFill-1.0.1-universal.dmg) · [版本说明、对应源码和 SHA-256 校验值](https://github.com/mjn-web/KeyFill/releases/tag/v1.0.1)

1. 打开 DMG，将 KeyFill 拖进 Applications（应用程序），推出磁盘映像，再从应用程序打开。若已有同名应用，先退出并备份旧版本。
2. 安装包包含 Apple 芯片和 Intel 两种架构，最低部署目标为 macOS 13。仅在 Apple 芯片 Mac 上进行打包检查，低版本系统和 Intel 未经实机验证。
3. 应用为本机临时签名，没有 Developer ID 签名或 Apple 公证。macOS 可能阻止首次启动。请先核对来源和校验值，参考 [Apple 的安全说明](https://support.apple.com/zh-cn/102445) 或自行编译。不要关闭系统安全保护。
4. 在系统设置的辅助功能中允许 KeyFill，先用菜单栏的「下一次使用测试数字」验证。详细步骤见下文。登录启动为可选配置。

## 兼容范围

当前按键映射限定为 Apple Magic Keyboard，Vendor ID 为 76，Product ID 为 800（0x0320）。用 `hidutil list` 核对设备。原型在 macOS 27.2.1 的一台 Mac 上验证，其他型号、系统版本和语言环境未全面验证。

| 场景 | 原型验证范围 |
| --- | --- |
| 系统设置、苹果「密码」App | 验证过内嵌本机认证框的按键填入 |
| App Store 从密码库自动填充 | 验证过内层本机解锁，外层 Apple 账户密码不由 KeyFill 管理 |
| Finder 管理员操作、PKG 安装、Chrome 查看密码 | 观察到系统独立授权窗口并触发映射，未逐项验证授权完成 |

不支持开机登录、解锁 Mac、终端 sudo、网页表单或任意第三方密码框。程序依赖系统进程、辅助功能控件层级和私有锁屏接口。系统更新可能导致识别或锁屏失败，请先实测，再决定是否使用。

## 从源码构建

需要 macOS 和 Xcode Command Line Tools。没有安装工具时先运行 `xcode-select --install`。在仓库根目录执行：

```sh
make test
make build
open build/KeyFill.app
```

在干净的源码目录运行 `make dmg` 可生成通用安装包。构建产物位于 `build/KeyFill.app`，采用本机临时签名，未经 Apple 公证。构建和测试不会安装登录项、读取钥匙串或修改键位。请勿同时运行多个版本。准备长期使用时，先退出测试实例，用访达将应用复制到「应用程序」后再授权。若已有同名应用，请先备份并检查已有登录项。

1. 在「系统设置 → 隐私与安全性 → 辅助功能」中允许 KeyFill。如果仍提示未授权，退出并重新打开。重新编译后可能需要移除旧授权再添加。
2. **先试填**。点击菜单栏图标，选择「下一次使用测试数字」。两分钟内打开一个受支持的本机授权框，点空白密码栏，等菜单变成「试填」后短按锁屏键。预期出现六个圆点。点取消，勿提交。测试模式只生效一次，到期后会恢复正常模式。
3. 确认接受风险后，在「设置或修改密码」输入两次相同的六位本机登录密码。应用只验证格式和两次输入一致性。登录密码改变后需要重新设置。
4. 每次使用前检查请求来源、当前账户和输入焦点。只有显示「填入」时才短按。检查结果后自行决定是否提交。图标未切换时，短按可能直接锁屏。

## 工作方式与数据

- 使用辅助功能接口核对安全输入框和系统认证组件。识别到目标后通过 `hidutil` 临时把锁屏键映射为 F18，窗口消失后撤销映射。程序占用全局 F18 快捷键，与改键工具可能冲突。
- 密码以通用密码项目存入登录钥匙串，服务名为 `local.keyfill.KeyFill`。填入时会在内存中处理明文并向目标进程发送模拟按键。没有剪贴板中转，不联网。辅助功能权限范围很广，建议在授权前审阅 [源码](Sources/main.m)。
- 「认证诊断」只在内存中保留最近 40 条状态变化，可手动清空。记录不含账号、密码、网址或窗口标题。「已发送」仅表示程序发出了按键。
- 识别和输入之间仍有时间差。若弹窗改变、数字不全或键位异常，请取消授权。意外退出后若锁屏键失效，可重新启动并正常退出 KeyFill，必要时重启 Mac。离开电脑前请确认已实际锁定。

## 可选登录启动

确认应用位于 `/Applications/KeyFill.app`，手动退出后运行以下命令。若已有同名登录项，请先核对，避免重复加载。

```sh
mkdir -p "$HOME/Library/LaunchAgents"
cp -n Resources/local.keyfill.KeyFill.plist "$HOME/Library/LaunchAgents/"
launchctl bootstrap "gui/$(id -u)" "$HOME/Library/LaunchAgents/local.keyfill.KeyFill.plist"
```

## 停用与卸载

临时停用可选择「暂停或恢复」。彻底移除时先在应用菜单中选择「删除已存密码」，再退出。若已安装上述登录项，运行 `launchctl bootout "gui/$(id -u)/local.keyfill.KeyFill"`，并在访达中删除 `~/Library/LaunchAgents/local.keyfill.KeyFill.plist`。最后撤销辅助功能权限并移除应用。删除应用本身不会清除钥匙串项目。

## 测试与反馈

`make test` 在模拟事件中检查长短按、暂停、目标变化、密码格式及诊断记录。它不会触发真实锁屏或发送密码。实机兼容性请使用「试填」验证。反馈时请注明系统版本、键盘型号、触发操作和脱敏后的诊断状态。不要上传密码、验证码、账户截图或其他隐私信息。

## 许可证

KeyFill 采用 [GNU General Public License v3.0](LICENSE)（仅第 3 版，SPDX 标识为 `GPL-3.0-only`）。你可以在遵守许可证的前提下使用、修改和分发本项目。分发受许可约束的二进制版本时，须按许可证要求提供对应源码。本软件按现状提供，不提供任何担保。
