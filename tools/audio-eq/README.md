# 音效引擎 (AudioEQ)
macOS Process Tap + 私有 Aggregate + biquad EQ + 限幅。不劫持默认输出；
崩溃/退出自动恢复原声；耳机/蓝牙/USB 自动 bypass；授权失败原声直通不无声。
预设 movie/music/voice/night/flat 走 defaults 域 org.unixnu.sheng.audio，
平板助手「音效预设」或 audio.sh 切换，引擎 0.5 秒内热生效。
首次开机需在 系统设置→隐私与安全性→系统音频录制 允许一次。
曲线为保守自研（高通保护+削浑浊+preamp余量+限幅），非杜比/MiSound原厂参数。
