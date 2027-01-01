# PD 充电修复（原装120W直连仍 CDP）
证据：诊断 type=1 adap=3 real=3(CDP) 4882mV/828mA，auth=0，PD字段无效；MiPPS认证只在 usb_type 6/7/8 启动（ShengChargeAuth.c:166-172），PD合同/泵/icl在ADSP固件，AP侧改不了合同本身。
已实现最接近修复：board.toml macOS kernel_args 加 ucsi-delay=5 + log-power=1。ShengBattery.cpp 默认 ucsiDelayMs=100ms，UCSI启动含 PPM_RESET（注释:163-164 PAN须在PPM_RESET前）；延迟5秒让ADSP先与原装头完成PD协商再做UCSI重置，避免重置把已谈好的PD打回CDP。log-power=1 开充电开机日志便于验证/报上游。
边界：ucsi-delay是上游已有诊断开关（ShengBattery.cpp:1130，上限600s），5秒为时序修复尝试、未真机验证；副作用DP AltMode/UCSI角色晚5秒。若仍CDP：拔线10秒翻面重插触发generation重探；仍不行带log-power日志报上游UCSI时序。不抄SD8E QC/Rp强写、不抄OPPO SuperVOOC（芯片不同烧口风险）。
验证标准：重跑doctor real=6/7/8、mv>5000、auth推进。
