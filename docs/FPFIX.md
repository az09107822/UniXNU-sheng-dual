# run16 指纹校验修复
根因：TA 被 stage-fingerprint-firmware.py 放进临时目录，再由 addon-add-dir.py
打包进 fingerprint-addon.bin（NGPUADD2，条目 firmware/qcom/sm8550/sheng/*.mbn），
临时目录随后删除，WORK_DIR 下没有散 .mbn 文件。旧校验 find 散文件必然失败（误报）。
修复：校验解析 WORK_DIR 下全部 NGPUADD2 addon，解压 TA 条目，
按 firmware/fingerprint/manifest.json 核大小+sha256（含 alt_sha256）。
缺失/篡改/无 addon 仍失败，不降低校验。合成 addon 实测：双 TA 过、缺一失败、篡改失败、无 addon 失败。
