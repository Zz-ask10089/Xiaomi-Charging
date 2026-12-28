#!/system/bin/sh
# [已修改] 保留厂商温控配置版：本版本从未屏蔽系统温控，卸载时不清空 /data/vendor/thermal 的内容。
# 仅作兜底：若之前装过原版模块导致该目录被 chattr +i 锁死，这里解锁一次并清理残留空目录。
if [[ -e /data/vendor/thermal ]]; then
    chattr -i /data/vendor/thermal /data/vendor/thermal/config 2>/dev/null
    find /data/vendor/thermal -mindepth 1 -maxdepth 1 -type d -exec sh -c 'chattr -i "$1" 2>/dev/null' _ {} \;
    find /data/vendor/thermal -type d -empty -delete 2>/dev/null
fi
# [v6新增][v12改写] 卸载时兜底摘除伪装挂载：
# 热区已改为自动发现(编号不固定)，这里三管齐下：
# 1) 按 /proc/mounts 反查所有 bind 了 ft_fake 的挂载点(最可靠)
# 2) 读 fake_state 里记录的 zones
# 3) 兜底旧版硬编码 64/66/59
grep -a ft_fake /proc/mounts 2>/dev/null | awk '{print $2}' | while read _mp; do
    [ -n "$_mp" ] && umount -l "$_mp" 2>/dev/null
done
for z in $(grep -a '^zones=' /data/adb/turbo-charge/fake_state 2>/dev/null | tail -1 | cut -d= -f2 | tr ',' ' ') 64 66 59; do
    umount -l /sys/devices/virtual/thermal/thermal_zone$z/temp 2>/dev/null
    umount -l /sys/class/thermal/thermal_zone$z/temp 2>/dev/null
done
rm -f /data/vendor/thermal/ft_fake
pkill -f /data/adb/modules/turbo-charge/freepps 2>/dev/null
rm -rf /data/adb/turbo-charge/ps
rm -rf /data/adb/turbo-charge
