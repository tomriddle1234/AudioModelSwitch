# Infuse 和 VLC 声道检查

在 UMC1820 上，输出顺序为 1 左前、2 右前、3 中置、4 LFE、5 左环绕、6 右环绕。先确认音频 MIDI 设置与播放器均输出多声道 PCM。Apple 解码器返回的内存顺序随编码变化，应读取实际布局标签。解码后的音轨顺序不一定等于声卡编号。

## 用 Infuse 检查五只音箱

1. 暂停其他音源。UMC1820 的第 4 路保持静音。接入虚拟驱动后选 5.0，尚未安装时可通过当前系统默认的 UMC1820 检查物理映射。后者会绕开应用的校正和折混。
2. 用 Infuse 打开 Local/AMS-Channel-Check.mp4。音量从低开始。每段 3 秒，前后留空，中间 2 秒应仅有画面高亮的音箱发声。顺序为左前 → 中置 → 右前 → 右环绕 → 左环绕，对应 1 → 3 → 2 → 6 → 5。音轨为 48 kHz 六声道 ALAC，LFE 全程为数字零。检查时关闭低频管理。
3. 若每段都只从左右响，先核对播放器是否降混、是否选中了正确的设备。若有一段从错误位置响，核对 MIDI 扬声器布局和物理接线。暂停后切换播放器，对比同一个文件。无需通过改变增益修复路由。
4. 软件启用后，2.0 模式下中置应从左右形成虚拟中置，环绕分别进入同侧前箱。「仅环绕」的原声模式仅末两段有声。已验收 T10 后再检查带炮模式。启用低频管理时即使 LFE 无信号也可能有低频进入低音炮。

此片只用于定位。信号取自 REW Speaker Cal 导出文件，附加 −15 dB 衰减和短淡入淡出。若需重建，安装 NumPy、Pillow、含 libx264 的 FFmpeg，使用 macOS 系统 Avenir Next 字体，选择一个未占用的输出名。

```sh
python3 Scripts/channel_check.py ../calibration_5ch/data/Pink_Spkr_-20_dBFS_48k_Float_LR.wav Local/AMS-Channel-Check.mp4
```

## Dolby 参考素材与离线结果

[Dolby Digital Plus Online Delivery Kit 的 MP4 页面](https://ott.dolby.com/OnDelKits/DDP/Dolby_Digital_Plus_Online_Delivery_Kit_v1.5/help_files/topics/kit_wrapper_MP4_multiplexed_streams.html)提供播放器参考素材。素材只保存在本机 Local 目录，未纳入 Git。

| 本地文件 | 本机观测 | 用途 |
|---|---|---|
| Dolby_Channel_ID_5.1.mp4 | 25 fps H.264、256 kbps E-AC-3。VLC 转码和 AVFoundation 解码均显示中置占主导，LFE 极低 | 检查解码兼容性，无法依此逐箱定标 |
| Dolby_CBI_514.mp4 | 50 fps H.264、448 kbps。AVFoundation 输出 5.1，六路均有内容 | 检查多声道路由。此次未验证高度层 |
| AMS-Channel-Check.mp4 | FFmpeg、VLC 转码及 AVFoundation 回读均符合高亮顺序 | 检查定位与折混 |

CBI 的本机解码顺序为 L、C、R、Ls、Rs、LFE，已按标签重排到监听总线。使用 CamillaDSP 文件输入与输出、软件电平 −12 dB、分频候选 80 Hz、T10 无 EQ，验证六种模式分别开关 EQ。12 种组合均只在预期端口输出，EQ 关闭时另校验了未分频主声道的逐样本混音。Local/CBI-routing.csv 记录各路整段数字 RMS（dBFS，−140 为计算下限）。数值不能作为听音位声压。实际 Infuse 播放、系统环回及声学校准需要独立确认。
