# 音质适配（小米平板 6S Pro → macOS）

## 先纠正口径
- 本机 **6扬声器**（4 中低音 + 2 高音），不是 8；8 扬是平板 6 Max。
- 6×CS35L43 功放，上 3 颗 slot0 / 下 3 颗 slot1，增益 18dB，16-bit I2S @48kHz。
- 无哈曼卡顿官方证据，不写。

## 现状（UniXNU 驱动）
- CoreAudio HAL 插件 + ADSP/GPR/AudioReach；功放 DSP bypass、无功放固件。
- 官方记录：播放发刺、**无扬声器 EQ、无扬声器保护**，下一步才加 EQ+保护。
- 采样率锁定 48kHz/16bit；改 96/192k 需改 ADSP 图+时钟+HAL 宣告，大工程不做。

## 能抄 / 不能抄
- 能抄：架构接法（6×CS35L43、I2C/MI2S、18dB、48kHz、4低2高）、实测目标（-20.5 LUFS 响度、频响曲线作 EQ 目标）。
- 不能抄（闭源）：杜比全景声引擎与 tuning、MiSound/ACDB 校准、CS35L43 DSP 调音与保护系数（.wmfw/.bin 专有二进制）、OPPO OPDAudioX 调音库。

## 已实现（本批）
- `scripts/oppo-adapt/audio.sh`：预设 movie/music/voice/night/flat + 保守自研曲线（高通保护、削浑浊、preamp 余量、限幅）+ 音量均衡回中，写偏好并读回校验。
- 系统级默认：first-setup 首次开机默认 movie 预设，清数据重装仍在。
- 平板助手「音效预设」按钮循环切换；doctor 报告预设+采样率。
- EQ DSP 引擎已实现（见下），授权后曲线真正生效。

## EQ 引擎（已实现 tools/audio-eq 音效引擎.app）
macOS Process Tap(全局混音,排除自身防反馈) + 私有 Aggregate + IOProc biquad + 限幅：
不劫持默认输出；mutedWhenTapped 崩溃/退出自动恢复原声不全系统无声；
授权失败不建 tap 原声直通、30秒重试不刷弹窗；只对内扬套预设，耳机/蓝牙/USB 自动 bypass。
系统级默认开机自动(登录项+first-boot打开)，清数据重装也在；预设0.5秒热切换。
不选 BlackHole/eqMac 虚拟声卡：宿主崩溃全系统无声、音量键脱节、GPL/收费再分发问题。
真机验证标准：doctor 引擎=on、切预设听感变化、拔耳机自动恢复、杀引擎原声立刻回来。

## 安全
无扬声器保护时不抬增益；preamp 留 -3~-8dB 余量+限幅，防破音伤单元。
