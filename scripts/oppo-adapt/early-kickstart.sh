#!/bin/sh
# 借鉴opd-early：登录后拉起工具(登录项已覆盖，此为兜底)
for app in 控制胶囊 ShengVirtualKeyboard 状态小助手 剪贴板历史 平板助手 音效引擎; do [ -d "$HOME/sheng-tools/$app.app" ] && open "$HOME/sheng-tools/$app.app" 2>/dev/null || true; done; echo done
exit 0
