#!/bin/sh
# Fn/Esc重映射：借鉴opd-keyboard-fn-esc；只对小米键盘盖VID/PID生效，装前先核对
echo "当前HID键盘："; ioreg -r -c IOHIDDevice -l 2>/dev/null | grep -iE "Product|VendorID|ProductID" | head -20
echo "确认键盘盖VID/PID后用hidutil映射Fn->Esc；OPPO的0x21CE/0xB907不适用于小米，未核对前不自动改。"
exit 0
