# 系统优化盘点（OPPO / SD8E / Puar / UniXNU官方 → 小米平板6S Pro）

原则：避开已撤销负优化（性能参数、Dock放大workaround、动画参数一律不加）。

## 能用且已实现（安全版）
| 优化 | 来源思路 | 实现 |
|---|---|---|
| 电池低电量/插电自动能量模式 | OPPO opd-tuned pmset转发框架 | optimize.sh pmset -b powermode 1 / -c 0（公开接口，不抄频率表） |
| 关powernap/tcpkeepalive/自动熄屏5分 | OPPO待机治理 | 已有first-setup省电段+seed daemon |
| 关休眠写盘hibernatemode0/standby0 | SD8E深睡治理思路 | optimize.sh（深睡未通，省写盘） |
| 关网络唤醒womp/proximitywake | Puar后台治理 | optimize.sh |
| 自动更新关下载/安装保留检查 | UniXNU installd卡顿 | 已有默认 |
| 关分析/Siri数据提交、崩溃弹窗 | 后台治理 | first-setup默认+optimize.sh |
| 网络/USB盘不写.DS_Store | Finder治理 | first-setup默认 |
| swap32G/120Hz锁定/PD延迟 | 本机实测 | 已有 |
| 定时器容差降唤醒 | 本机审计 | 已有round修复 |

## 不能用（原因）
- OPPO opd-tuned频率/温度31旋钮：SM8845数值，抄到SM8550有害；无kern.sheng.power_mode驱动接口。
- OPPO 144Hz/HBM/ULPS/SuperVOOC：LCD120上限/协议不同。
- SD8E NPU/CDSP投票、Adreno830调优、67W：SM8750专属。
- Puar Mihomo代理/GPL组件：不引入。
- UniXNU Dock放大workaround、动画/性能参数：用户已撤销负优化，不加。
- Spotlight全关、杀installd/mds：治标有害，不做。
- 内核cpufreq/thermal参数：无真机验证，不乱改。

## 验证
真机：optimize.sh status看powermode、doctor报告、待机一晚掉电对比。未验证前不宣称省电幅度。
恢复：optimize.sh revert。
