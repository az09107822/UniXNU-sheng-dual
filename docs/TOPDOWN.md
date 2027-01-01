# 从上到下自检（性能/耗电/内存/日志体积/权限最小化）

对象：仓库 main `4d63821`（899 文件）+ 本目录暂存修复。自检 332/332 PASS，致命 0。
检查器 `docs/check_topdown.py`，逐项记录 `docs/SELFCHECK-TOPDOWN.txt`。

## 抓到并已修复暂存
1. 音效引擎每 0.5 秒无条件写 2 个 UserDefaults + 改标题 → 只在状态变化时写，定时器 1 秒+tolerance 0.5。
2. 平板助手焦点轮询每 1.5 秒起 osascript、且每轮重复 open 键盘 → 3 秒一轮、15 秒冷却；`run()` 管道 data 竞态加锁、10 秒超时防挂死主线程。
3. 状态小助手菜单没打开也每 5 秒采 CPU/内存/swap → 关着只更新电量/热标题，打开瞬间补采。
4. first-boot 已完成标记存在时仍每 5 分钟被唤醒写日志 → 自我停用 agent 后退出（日志本身已有 1MB 轮转）。
5. 诊断包先写后 chmod 600 有短暂可读窗口 → 写前 `umask 077`。
6. 充电提示音轮询 15 秒 → 30 秒。
7. 脚本 `chmod +x` 给所有人执行 → `chmod 700`（app 二进制 `u+x`）。
8. multiboot 构建 job 全程 `contents: write` → 构建只读，写权限只给勾选 publish_release 时才跑的独立 publish job（下载产物再发 Release，zip 名/内容不变；root-storage 失败时不再先发 Release，更安全）。
9. copy-seed-cache / export-cached-seed 无超时 → `timeout-minutes: 30`。

## 查过没问题
剪贴板历史 30 条×2 万字内存上限、只存内存、保密类型跳过；快传分块 256K 不整文件进内存、单文件/文字上限、日志简洁（快传无密码是用户决定，不改）；键盘/胶囊 5 秒轮询+tolerance；swap 32GiB 上限；powernap/tcpkeepalive 关、低电量不强制、120Hz 不超频；全部 workflow 有 permissions、无 write-all/id-token/pull_request_target；无 chmod 777/666、无 caffeinate 常驻。

## 残余如实
miejianguo NOPASSWD 全权限是用户免密码决定，不收紧（收紧会破坏免密码体验）；Swift 需 CI 编译，真机耗电/流畅需真机验证；publish job 拆分需一次勾选 publish_release 的构建实证（默认关，不影响正常构建）。
