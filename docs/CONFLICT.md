# 深度优化冲突检查（中文大白话）
查了 optimize/Dock/swap32/120Hz/PD延迟/音质EQ/省电/powernap/自动更新/定时器互相叠加。
## 抓到并已修（暂存）
1. 低电量模式(powermode1)限CPU/GPU可能降刷新，与120Hz/Dock/音效冲突变卡 → 默认不开，用户明确SHENG_LOW_POWER=1才开；doctor会提醒。
2. optimize revert恢复standby/womp深睡网络唤醒，与省电冲突且深睡未通可能睡死 → revert只恢复安全值。
3. 重跑setup覆盖用户选的刷新60/90、音效预设、Dock设置 → 只在没设过时写默认。
4. optimize标记只代表defaults段，pmset段在optimize.sh，文档已注明不假装。
5. 充电提示音5秒轮询耗电 → 15秒。
## 查过不冲突
swap32+hibernatemode0(不写大休眠文件)、powernap/tcpkeepalive关+自动更新只检查不下载、120Hz+Dock关放大、PD ucsi-delay5只晚5秒、定时器都有tolerance、音效耳机自动直通。
## 残余
真机看：电池模式流畅度、待机掉电、音效爆音。Swift需CI编译。
