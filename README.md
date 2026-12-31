# Audio Model Switch

在 Windows 上一键切换日常直出、立体声和多声道监听。听音乐时让主箱直连声卡，看电影时把对白送到 HDMI 电视，把环绕声送到光纤音箱。切回日常或正常退出时，面板会把它接管的默认播放设备切回主声卡。

![Audio Model Switch 的 5.1 面板，左侧为声道试听，右侧为分频与延时控制](docs/panel.png)

## 六种监听模式

面板获得焦点时按数字键 **1–6** 切换。最小化后右击托盘图标也能选择模式，双击可恢复面板。

| 键位 | 模式 | 节目信号去向 |
| --- | --- | --- |
| 1 | 日常直出 | Windows 直接输出到主声卡，低音由硬件控制 |
| 2 | 5.1 环绕 | 主箱与低音炮走 ASIO，中置走 HDMI，左右环绕走 S/PDIF |
| 3 | 4.1 环绕 | 中置折入左右主箱，保留低音炮及光纤环绕 |
| 4 | 2.1 音箱 | 中置和环绕折入左右主箱，独立发送低频通道 |
| 5 | 2.0 全频 | 全频双声道，舍弃独立 LFE 信号 |
| 6 | 仅后环绕 | 将与 2.0 相同的全频双声道只送到光纤，方便单独听后箱 |

**播放要求**　播放器或游戏选系统默认输出，电影音轨由播放器解码为多声道 PCM。直连硬件、独占 ASIO 或压缩码流直通可能绕过面板。普通双声道节目在 5.1 模式下不会自动生成中置和环绕声，想用后箱听立体声请按 **6**。

## 依赖与设备布局

本项目是面向固定通道布局的 Windows 控制面板。公开仓库提供源码、构建资源和空白设备模板。设备映射由各自在本机填写。

| 依赖 | 用途 |
| --- | --- |
| Windows 10/11 x64 和 [.NET Framework 4.8](https://dotnet.microsoft.com/en-us/download/dotnet-framework/net48) | 运行 WinForms 界面，使用 Framework x64 编译器构建 |
| [Voicemeeter Banana](https://vb-audio.com/Voicemeeter/banana.htm) | 虚拟输入、ASIO 主时钟、WDM 输出与总线分配 |
| [Equalizer APO](https://sourceforge.net/projects/equalizerapo/) | 使用自带的 `VoicemeeterClient.exe` 在输出总线上处理混音、分频与延时 |
| 主声卡 ASIO 驱动、HDMI 和光纤音频驱动 | 提供三路物理输出。参考布局使用 ZOOM L6、电视扬声器和一对光纤环绕箱 |

参考软件版本为 Banana 2.1.3.4 和 Equalizer APO 1.4.2。当前代码按以下默认安装路径查找文件。

- `C:\Program Files (x86)\VB\Voicemeeter\VoicemeeterRemote64.dll`
- `C:\Program Files\EqualizerAPO\VoicemeeterClient.exe`
- `C:\Program Files\EqualizerAPO\config\config.txt`

使用 **48 kHz**。A1 主声卡需要至少四路 ASIO 输出，1/2 送主箱，3/4 发送同一低频信号。A2 将中置复制到 HDMI 左右两路，A3 将环绕左右送到光纤。仅后环绕仍由 A1 提供时钟，节目只发往 A3。更换声卡时请核对真实的物理通道顺序。界面中的 L6、CH6、LG 等名称沿用参考布局。

> 如果主箱信号在硬件上也送入低音炮，关闭软件 LFE 仍可能听到低音炮。面板不修改调音台场景、推子或硬件音量。

## 编译和预览

在 Windows 终端中执行以下命令。编译不需要安装 Python、Node.js 或第三方 NuGet 包。建议在可写目录构建，更新已有程序前先正常退出运行中的面板。

```powershell
git clone https://github.com/tomriddle1234/AudioModelSwitch.git
Set-Location AudioModelSwitch
.\build.cmd --offline
.\AudioModelSwitch.exe --preview
```

`build.cmd` 调用 `%WINDIR%\Microsoft.NET\Framework64\v4.0.30319\csc.exe`，生成 `AudioModelSwitch.exe` 和 `ChannelTest.exe`。保留仓库中的 `reference.pcm` 和 `Monitor.ico`，它们是构建输入。

- **只看界面**　`--preview` 输出六张模式图、`balance.png` 和 `about.png`，无需真实设备配置，不打开播放设备。
- **离线检查**　`build.cmd --offline` 检查模式、分频偏好、试听数据和环绕平衡，使用模拟参数验证 A3 控制，不连接混音器。
- **完整检查**　不带参数的 `build.cmd` 会运行实际 APO Benchmark。它临时写入本机路由并恢复，请在完成 APO 配置、退出面板和 APO 客户端后执行。

## 首次配置

### 1. 填写本机设备

在项目根目录使用 PowerShell 7。下面的命令只在本地文件不存在时复制模板，并列出 Windows 播放端点。

```powershell
if (!(Test-Path .\devices.local.json)) {
    Copy-Item .\devices.example.json .\devices.local.json
}
Get-PnpDevice -Class AudioEndpoint -PresentOnly |
    Where-Object { $_.InstanceId -like 'SWD\MMDEVAPI\{0.0.0.*' } |
    Select-Object FriendlyName, @{Name='EndpointId'; Expression={ $_.InstanceId.Split('\')[-1] }} |
    Format-List
```

把对应的 `EndpointId` 填进 [模板](devices.example.json) 的本地副本。四个 ID 必须互不相同。设备名从 Banana 的硬件输出菜单按原样抄写，去掉菜单中的 `ASIO:` 或 `WDM:` 前缀。

| JSON 字段 | 填写内容 |
| --- | --- |
| `voicemeeterInputId` | Voicemeeter Input 主虚拟播放端点，使用 VAIO，勿选 AUX 或 VAIO3 |
| `mainOutputId` | 日常直出的主声卡 Windows 播放端点 |
| `centerOutputId` | 中置电视的 HDMI 播放端点 |
| `surroundOutputId` | 后环绕的 S/PDIF 数字播放端点 |
| `mainAsio` | A1 的 ASIO 驱动名 |
| `centerWdm` | A2 的 HDMI WDM 设备名 |
| `surroundWdm` | A3 的光纤 WDM 设备名 |
| `apoBaseSha256` | 下一步得到的原始 APO 配置校验值，仅安装脚本使用 |

### 2. 备份并配置 Equalizer APO

先安装依赖并退出面板、Banana 和 APO 的 Voicemeeter 客户端。以下命令为**首次安装**保存原始配置。已有备份时不要覆盖，尤其不要把已含本项目 `Include` 的文件当作原件。

```powershell
$original = 'C:\Program Files\EqualizerAPO\config\config.txt'
$backup = '.\backup\pre-native\config.txt'
if (!(Test-Path $backup)) {
    New-Item -ItemType Directory -Force -Path .\backup\pre-native | Out-Null
    Copy-Item -LiteralPath $original -Destination $backup
}
(Get-FileHash -LiteralPath $backup -Algorithm SHA256).Hash
```

将输出的 64 位十六进制字符串写入本机 `apoBaseSha256` 字段。检查原有 APO 配置是否包含对所有设备生效的增益或滤波。确认后运行以下命令，写入 Program Files 时需要相应权限。

```powershell
.\Install-Apo.ps1
.\AudioModelSwitch.exe
```

安装脚本核对备份与现有配置，在 APO 配置目录写入 `AudioModelSwitch.txt`，并将其限定于 Voicemeeter 的 A1、A2、A3 输出。若配置有外部修改，脚本会停止。更新时请保留原始备份和本地 JSON。要移除集成，正常退出面板后仅移除本项目的三行设备选择及引用，保留其他自定义设置。

### 3. 试听与校准

- **先调低硬件音量**。选 5.1 后依次点击 L、R、C、LFE、SL、SR。每次试听 6 秒，再点一次或按 Esc 可停止。试听临时中断节目，结束后恢复。
- **分频**。5.1 和 4.1 默认关闭，2.1 默认开启。三者分别记忆开关，共用一个 40–120 Hz 的 LR4 分频点，默认 85 Hz。2.0 和仅后环绕保留全频。
- **延时**。拖动旋钮或滚轮微调，Shift 慢调，右键或双击恢复初值。前置、中置、环绕三组延时跨模式共用。光纤左右互换适用于实际使用后箱的模式。
- **电平**。0 dB 表示单位增益，多个声道相加仍可能过峰。顶栏表头约每 125 ms 采样一次，不能代替逐样本削波检测。默认保留驱动缓冲配置。

### 4. 环绕平衡

在右侧 **环绕平衡 → 调节** 打开。默认旁路。先选「仅后环绕」，用 SL 和 SR 试听确认较响的一侧，再在弹窗中选中它。平衡绑定到该音箱的实际 A3 输出，切换左右互换时 SL／SR 标签会跟着更新。

![环绕平衡示例，8 Ω 副箱与 1.50 Ω 往返线阻，衰减左环绕](docs/balance.png)

1. 填入副箱标称阻抗和正负导线的**往返总电阻**。若测量值已包含两根线，直接填入，不要再乘二。8 Ω 是初始示例，按实际音箱修改。
2. 开启平衡。线阻、增益、保留幅度是同一项调整，可任选其一输入或用上下键微调。线阻与增益步进分别为 0.01 Ω 和 0.01 dB，幅度步进为 0.01 个百分点。已知两箱的实测声压差时，可直接输入较响一侧应衰减的负 dB 值。
3. 5.1、4.1 和仅后环绕共用这项校准。播放时可切换开关对比。「归零」回到等电平，「取消」撤销本次调整，「保存」将设置写入本机。日常直出、2.0 和 2.1 不应用校准。

用副箱标称阻抗 Z 和串联线阻 R 估算分压，幅度比为 `Z / (Z + R)`，增益为 `20 × log10(幅度比)` dB。百分比表示保留的信号幅度。扬声器阻抗随频率变化，建议用听音位实测结果微调。若主副箱通过数字线或线路电平相连，这个扬声器线分压模型不适用。

面板只控制 Voicemeeter Banana 的 A3 Master EQ 逐声道 Trim，按原值衰减选中一路，不提升另一侧。节目和试听共用这一输出级。关闭平衡或离开环绕输出时恢复原 Trim 和 EQ 开关。若检测到已旁路的非平坦 EQ、接口不可用或写入未确认，卡片会显示「未确认」，点击查看原因。

## 关于与隐私

点击右上角 **About**、按 **F1** 或从托盘菜单打开项目介绍。按 **Esc** 关闭。仅点击 GitHub 链接时才打开浏览器。

![About 项目介绍与软件依赖](docs/about.png)

`devices.local.json`、`balance.local.json`、`crossover.ini`、`surround-wdm.ini`、会话恢复文件、备份与编译产物都保留在本机。分享配置时请使用空白模板，避免公开设备 ID、录音环境或其他个人信息。

## 许可证

[GNU General Public License v3.0](LICENSE)。Voicemeeter、Equalizer APO 和硬件驱动需另行安装，各自适用其原有许可。
