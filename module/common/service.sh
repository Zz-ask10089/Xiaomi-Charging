#!/system/bin/sh
MODDIR=${0%/*}
[[ -f /data/adb/turbo-charge/log.txt ]] && mv -f /data/adb/turbo-charge/log.txt /data/adb/turbo-charge/log.txt.old
echo "等待手机启动完毕，以确保时间准确。若只看到这一行内容，请立即联系模块作者！" > /data/adb/turbo-charge/log.txt
until [[ "$(getprop service.bootanim.exit)" == "1" ]]; do
    sleep 1
done
echo "手机启动完毕" >> /data/adb/turbo-charge/log.txt
echo "" >> /data/adb/turbo-charge/log.txt
# [已修改] 保留厂商温控配置：不再清空/锁定 /data/vendor/thermal
# [已修改][自愈] 解锁可能被原版模块 chattr +i 锁死的温控策略目录，让厂商温控能正常读写
if [[ -d /data/vendor/thermal ]]; then
    chattr -i /data/vendor/thermal 2>/dev/null
    chattr -i /data/vendor/thermal/config 2>/dev/null
fi
# FreePPS：上游二进制的路径已适配到 /data/adb/turbo-charge/ps，默认启用；
# 通过模块详情页 action.sh 可在不重启的情况下切换 free=1/0。
mkdir -p /data/adb/turbo-charge/ps 2>/dev/null
[[ -f /data/adb/turbo-charge/ps/free ]] || printf '1' > /data/adb/turbo-charge/ps/free
cp -f ${MODDIR}/freepps.prop /data/adb/turbo-charge/ps/module.prop 2>/dev/null
pkill -f "${MODDIR}/freepps" 2>/dev/null
nohup ${MODDIR}/freepps > /dev/null 2>&1 &
nohup ${MODDIR}/turbo-charge > /dev/null 2>&1 &
sleep 1
first_process=$(ps -eo comm,pid | grep "turbo-charge" | awk '{print $2}')
nohup ${MODDIR}/turbo-charge >> /data/adb/turbo-charge/log.txt 2>&1 &
sleep 60
[[ -n "${first_process}" ]] && kill ${first_process}

# [已修改] 亮屏满血充电: 温度伪装+真实温度关断看门狗
nohup ${MODDIR}/fake_charge.sh > /dev/null 2>&1 &
