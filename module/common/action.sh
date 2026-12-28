#!/system/bin/sh

# FreePPS 手动开关：KernelSU / APatch / Magisk 模块详情页的“操作”按钮会调用此脚本。
MODDIR=${0%/*}
FREE_FILE=/data/adb/turbo-charge/ps/free

mkdir -p /data/adb/turbo-charge 2>/dev/null
if [ ! -f "$FREE_FILE" ]; then
    printf '1' > "$FREE_FILE"
fi

FREE_VALUE=$(tr -d '[:space:]' < "$FREE_FILE" 2>/dev/null)
if [ "$FREE_VALUE" = "1" ]; then
    printf '0' > "$FREE_FILE"
    echo '⏸️ FreePPS 已暂停（PPS 锁定关闭）'
else
    printf '1' > "$FREE_FILE"
    echo '✅ FreePPS 已启用（PPS 锁定开启）'
fi

exit 0
