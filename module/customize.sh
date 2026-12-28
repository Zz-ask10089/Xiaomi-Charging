SKIPUNZIP=1

check_file()
{
    ui_print " --- 检查所需文件是否存在 ---"
    temp_file=$(ls /sys/class/power_supply/*/temp 2>/dev/null)
    current_max_file=$(ls /sys/class/power_supply/*/constant_charge_current_max /sys/class/power_supply/*/fast_charge_current /sys/class/power_supply/*/thermal_input_current 2>/dev/null)
    for i in $(ls /sys/class/thermal | grep "thermal_zone"); do
        if [[ -f "/sys/class/thermal/${i}/type" ]]; then
            temp_sensor=$(cat /sys/class/thermal/${i}/type 2>/dev/null)
            for j in lcd_therm quiet_therm conn_therm modem_therm wifi_therm mtktsbtsnrpa mtktsbtsmdpa mtktsAP modem-0-usr modem1_wifi ddr-usr cwlan-usr; do
                [[ "${temp_sensor}" == "${j}" ]] && have_temp_sensor=1 && break
            done
        fi
        [[ -n "${have_temp_sensor}" ]] && break
    done
    if [[ ! -f "/sys/class/power_supply/battery/status" ]]; then
        no_battery_status=1
    fi
    if [[ ! -f "/sys/class/power_supply/battery/capacity" ]]; then
        no_battery_capacity=1
    fi
    if [[ ! -f "/sys/class/power_supply/battery/charging_enabled" && ! -f "/sys/class/power_supply/battery/battery_charging_enabled" && ! -f "/sys/class/power_supply/battery/input_suspend" && ! -f "/sys/class/qcom-battery/restricted_charging" ]]; then
        no_suspend_file=1
    fi
    if [[ -n "${no_battery_status}" ]]; then
        ui_print " ！由于找不到有关文件，“伪”旁路供电功能无法根据手机的充电状态而自动启停，详情请看程序运行时的log文件！"
    fi
    if [[ -n "${no_battery_status}" || -n "${no_battery_capacity}" || -n "${no_suspend_file}" ]]; then
        ui_print " ！由于找不到有关文件，电量控制功能失效，详情请看程序运行时的log文件！"
        no_power_control=1
    fi
    if [[ ! -f "/sys/class/power_supply/battery/step_charging_enabled" ]]; then
        ui_print " ！由于找不到有关文件，阶梯充电控制的所有功能失效，详情请看程序运行时的log文件！"
        no_step_charging=1
    elif [[ -n "${no_battery_capacity}" ]]; then
        ui_print " ！由于找不到部分有关文件，阶梯式充电控制的部分功能失效，详情请看程序运行时的log文件！"
    fi
    if [[ -z "${current_max_file}" ]]; then
        ui_print " ！由于找不到有关文件，有关电流的所有功能（包括“伪”旁路供电功能）失效，详情请看程序运行时的log文件！"
        no_current_change=1
    fi
    if [[ -z "${temp_file}" || -n "${no_battery_status}" ]]; then
        ui_print " ！由于找不到有关文件，充电时强制显示28℃功能失效，详情请看程序运行时的log文件！"
        no_force_temp=1
    fi
    if [[ -z "${no_force_temp}" || -z "${no_current_change}" ]]; then
        if [[ -z "${have_temp_sensor}" ]]; then
            if [[ -n "${no_force_temp}" ]]; then
                ui_print " ！由于找不到有关温度传感器，温度控制功能失效，详情请看程序运行时的log文件！"
            else
                ui_print " ！由于找不到有关温度传感器，温度控制及充电时强制显示28℃功能失效，详情请看程序运行时的log文件！"
                no_force_temp=1
            fi
        fi
        [[ -n "${no_step_charging}" && -n "${no_power_control}" && -n "${no_force_temp}" && -n "${no_current_change}" && -z "${have_temp_sensor}" ]] && force_exit=1
    else
        [[ -n "${no_step_charging}" && -n "${no_power_control}" && -n "${no_force_temp}" && -n "${no_current_change}" ]] && force_exit=1
    fi
    if [[ -n "${force_exit}" ]]; then
        ui_print " ！所有的所需文件均不存在，完全不适配此手机，安装失败！"
        ui_print " "
        rm -rf ${MODPATH}
        exit 1
    fi
    ui_print " - 检查完毕，开始安装"
}

print_modname()
{
    ui_print " "
    ui_print " ********************************************************"
    ui_print " "
    ui_print " - 模块: $(grep '^name=' ${TMPDIR}/module.prop | sed 's/^name=//g')"
    ui_print " - 模块版本: $(grep '^version=' ${TMPDIR}/module.prop | sed 's/^version=//g')"
    ui_print " - 作者: $(grep '^author=' ${TMPDIR}/module.prop | sed 's/^author=//g')"
    ui_print " "
    ui_print " ********************************************************"
    ui_print " "
}

print_info()
{
    ui_print " "
    ui_print " ********************************************************"
    ui_print " "
    ui_print " - 可修改/data/adb/turbo-charge/option.txt来更改一些参数，即时生效"
    ui_print " - log文件为同目录的log.txt，包含文件检测、配置更改等信息"
    ui_print " "
    ui_print " ********************************************************"
    ui_print " "
    ui_print " - 本版本为“保留厂商温控配置”版：不屏蔽、不删除系统温控配置"
    ui_print " "
    ui_print " ！！！卸载模块请务必在Magisk中卸载！！！"
    ui_print " ！！！或手动执行模块目录下的uninstall.sh文件后再删除模块目录！！！"
    ui_print " "
    ui_print " ********************************************************"
    ui_print " "
    ui_print " -      ↓模块介绍↓"
    ui_print " - 保留厂商温控配置；充电时持续修改电池温度，让系统认为电池温度一直是28℃（FORCE_TEMP 可关）"
    ui_print " - 持续修改充电电流，以达到最快充电速度"
    ui_print " - 可选添加温控，若添加，默认当手机温度高于52℃时最高充电电流限制为2A"
    ui_print " - 可选添加电量控制，若添加，默认电量到达95%时断电，小于等于80%时恢复充电"
    ui_print " - 可选是否关闭阶梯式充电，若选是，默认电量大于15%时关闭阶梯式充电，电量小于等于15%时开启阶梯式充电"
    ui_print " - 可选是否启用“伪”旁路充电，但请注意是“伪”，因为并不是真的旁路供电，而是直接将充电电流降低至500mA"
    ui_print " "
    ui_print " ！！！若手机体感温度过高，请立即拔下充电器并将手机静置在阴凉处！！！"
    ui_print " "
    ui_print " ********************************************************"
    ui_print " "
}

check_old_option()
{
    for i in $(seq $#); do
        VARIABLE=$(eval echo '${'"${i}"'}')
        VALUE=$(grep "^${VARIABLE}=" /data/adb/turbo-charge/option.txt | sed "s/^${VARIABLE}=//g")
        VALUE_DEFAULT=$(grep "^${VARIABLE}=" ${TMPDIR}/option.txt | sed "s/^${VARIABLE}=//g")
        if [[ -z "${VALUE}" ]]; then
            ui_print "  - ${VARIABLE}不存在，使用默认值${VALUE_DEFAULT}"
        elif [[ -z "$(echo "${VALUE}" | grep '^[[:digit:]]*$')" ]]; then
            ui_print "  - ${VARIABLE}的值为空或非纯数字（正整数），使用默认值${VALUE_DEFAULT}"
        elif [[ "${VALUE}" -gt 2147483647 ]]; then
            ui_print "  - ${VARIABLE}的值大于2147483647，这是不被允许的，使用默认值${VALUE_DEFAULT}"
        elif [[ "${VALUE}" -eq 0 && "${VARIABLE}" == "CYCLE_TIME" ]]; then
            ui_print "  - ${VARIABLE}的值等于0，这是不被允许的，使用默认值${VALUE_DEFAULT}"
        else
            ui_print "  - ${VARIABLE}的值为${VALUE}，将此值写入新配置文件"
            sed -i "s/^${VARIABLE}=.*/${VARIABLE}=${VALUE}/g" ${TMPDIR}/option.txt
        fi
    done
}

on_install()
{
    if [[ -f /data/adb/turbo-charge/option.txt ]]; then
        ui_print " 旧配置文件存在，开始读取旧配置文件的配置"
        check_old_option CYCLE_TIME FORCE_TEMP CURRENT_MAX STEP_CHARGING_DISABLED
        check_old_option TEMP_CTRL POWER_CTRL STEP_CHARGING_DISABLED_THRESHOLD
        check_old_option CHARGE_STOP CHARGE_START TEMP_MAX HIGHEST_TEMP_CURRENT
        check_old_option RECHARGE_TEMP BYPASS_CHARGE
        check_old_option FAKE_TEMP FAKE_CUTOFF FAKE_RESUME
        # FAKE_ZONES 是字符串值(auto 或编号列表)，不走纯数字校验，原样保留
        OLD_FZ=$(grep '^FAKE_ZONES=' /data/adb/turbo-charge/option.txt 2>/dev/null | tail -1 | sed 's/^FAKE_ZONES=//')
        if [[ -n "${OLD_FZ}" ]]; then
            ui_print "  - FAKE_ZONES 的值为${OLD_FZ}，将此值写入新配置文件"
            sed -i "s/^FAKE_ZONES=.*/FAKE_ZONES=${OLD_FZ}/g" ${TMPDIR}/option.txt
        fi
    else
        ui_print " 旧配置文件不存在，使用默认配置"
        ui_print "  - 添加温控，当温度高于52℃时限制最高充电电流为2A，低于45℃时恢复"
        ui_print "  - 不添加电量控制"
        ui_print "  - 不关闭阶梯式充电"
        ui_print "  - 启用强制显示28℃功能"
        ui_print "  - 禁用“伪”旁路供电功能"
    fi
    ui_print " "
    ui_print " ********************************************************"
    ui_print " "
    [[ -f /data/adb/turbo-charge/bypass_charge.txt ]] && BYPASS_APP=$(grep -v -E "#|^$" /data/adb/turbo-charge/bypass_charge.txt)
    if [[ -n "${BYPASS_APP}" ]]; then
        echo " 以下APP包名位于旧的“伪”旁路供电列表中，将会写入到新的“伪”旁路供电列表"
        for s in ${BYPASS_APP}; do
            ui_print "  - ${s}"
            echo "${s}" >> ${TMPDIR}/bypass_charge.txt
        done
        ui_print " "
        ui_print " ********************************************************"
        ui_print " "
    fi
    cp -af ${TMPDIR}/turbo-charge ${TMPDIR}/module.prop ${TMPDIR}/service.sh ${TMPDIR}/uninstall.sh ${TMPDIR}/action.sh ${TMPDIR}/freepps ${TMPDIR}/freepps.prop ${TMPDIR}/FreePPS-NOTICES ${MODPATH}
    chmod 0755 ${MODPATH}/action.sh ${MODPATH}/freepps 2>/dev/null
    # [新增] 安装 WebUI 后端到运行时路径（前端写死 /data/adb/modules/<id>/webui_helper.sh）
    cp -af ${TMPDIR}/webui_helper.sh ${MODPATH}/webui_helper.sh
    cp -af ${TMPDIR}/fake_charge.sh ${MODPATH}/fake_charge.sh
    chmod 0755 ${MODPATH}/fake_charge.sh 2>/dev/null
    # [新增] 安装 WebUI 前端：${MODPATH}/webroot/index.html
    mkdir -p ${MODPATH}/webroot
    cp -af ${TMPDIR}/webroot/index.html ${MODPATH}/webroot/index.html
    chmod 0644 ${MODPATH}/webui_helper.sh ${MODPATH}/webroot/index.html 2>/dev/null
    [[ -s ${MODPATH}/webui_helper.sh ]] || ui_print " ！警告：webui_helper.sh 安装失败，WebUI 将无法使用"
    [[ -s ${MODPATH}/webroot/index.html ]] || ui_print " ！警告：webroot/index.html 安装失败，WebUI 将无法使用"

    [[ ! -d /data/adb/turbo-charge ]] && mkdir -p /data/adb/turbo-charge
    cp -af ${TMPDIR}/option.txt ${TMPDIR}/bypass_charge.txt /data/adb/turbo-charge
    # [已修改] 保留厂商温控配置：不再用空文件屏蔽 /system/vendor 下的 thermal*/powerhint* 等配置，
    # [已修改] 也不再锁定 /data/vendor/thermal，系统厂商温控策略保持原样生效。
    # [已修改][自愈] 解锁温控策略目录（从原版模块升级时，它可能被 chattr +i 锁死）
    if [[ -d /data/vendor/thermal ]]; then
        chattr -i /data/vendor/thermal 2>/dev/null
        chattr -i /data/vendor/thermal/config 2>/dev/null
        ui_print " 已解锁 /data/vendor/thermal 温控策略目录"
    fi
}

set_permissions()
{
    set_perm_recursive  ${MODPATH}  0  0  0755  0777
    set_perm_recursive  /data/adb/turbo-charge  0  0  0755  0777
    # [新增] set_perm_recursive 会把文件统一提到 0777，这里把 WebUI 文件回正
    chmod 0755 ${MODPATH}/webui_helper.sh 2>/dev/null
    chmod 0644 ${MODPATH}/webroot/index.html 2>/dev/null
    chmod 0755 ${MODPATH}/webroot 2>/dev/null
}

unzip -oj "${ZIPFILE}" module.prop 'common/*' freepps.prop FreePPS-NOTICES -d ${TMPDIR} >&2
# [新增] WebUI 前端单独解出并保留 webroot/ 目录结构（上面的 -j 会丢目录层级）
unzip -o "${ZIPFILE}" 'webroot/*' -d ${TMPDIR} >&2
print_modname
check_file
print_info
on_install
set_permissions
