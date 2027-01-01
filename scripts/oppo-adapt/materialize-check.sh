#!/bin/sh
# 借鉴opd-materialize-library-apple：只检查/Library/Apple物化状态
ls /Library/Apple 2>/dev/null && echo "Library/Apple存在" || echo "Library/Apple不存在，Xcode CLT/.pkg可能受影响，需种子构建时物化"
