#!/system/bin/sh
# 充电加速(保留温控版) WebUI 后端
# 由 webroot/index.html 通过 KernelSU/APatch 的 root 桥接调用：
#   sh /data/adb/modules/turbo-charge/webui_helper.sh <action> [args]
# 所有输出为纯文本；需要传输任意内容时用 base64，避免引号/换行被桥接层破坏。

CONF_DIR=/data/adb/turbo-charge
CONF=$CONF_DIR/option.txt
BYPASS=$CONF_DIR/bypass_charge.txt
LOG=$CONF_DIR/log.txt
MODDIR=/data/adb/modules/turbo-charge
THERMAL=/data/vendor/thermal

# 白名单：key 与取值范围（min max）
# FAKE_ZONES 是唯一的字符串键(auto 或 "64,66,59")，不走 is_int/范围校验，
# 在 do_set 与 write_conf 里各有专门分支。
KEYS="CYCLE_TIME FORCE_TEMP CURRENT_MAX STEP_CHARGING_DISABLED TEMP_CTRL POWER_CTRL STEP_CHARGING_DISABLED_THRESHOLD CHARGE_STOP CHARGE_START TEMP_MAX HIGHEST_TEMP_CURRENT RECHARGE_TEMP BYPASS_CHARGE FAKE_TEMP FAKE_CUTOFF FAKE_RESUME FAKE_ZONES"
range_of() {
    case "$1" in
        CYCLE_TIME)                         echo "1 3600" ;;
        FORCE_TEMP|STEP_CHARGING_DISABLED|TEMP_CTRL|POWER_CTRL|BYPASS_CHARGE) echo "0 1" ;;
        CURRENT_MAX|HIGHEST_TEMP_CURRENT)   echo "0 2147483647" ;;
        TEMP_MAX)                           echo "20 70" ;;
        RECHARGE_TEMP)                      echo "10 70" ;;
        FAKE_TEMP)                         echo "0 35" ;;   # 0=关闭功能，必须放行
        FAKE_ZONES)                        echo "0 0" ;;  # 字符串键，专用分支校验，这里仅占位
        FAKE_CUTOFF|FAKE_RESUME)          echo "30 60" ;;
        STEP_CHARGING_DISABLED_THRESHOLD)   echo "0 70" ;;
        CHARGE_STOP|CHARGE_START)           echo "1 100" ;;
        *)                                  echo "0 2147483647" ;;
    esac
}

# 白名单判定（供 do_set / write_conf 共用）
known_key() {
    # 注意：循环变量必须用私有名，不能叫 k——write_conf 用 k 作行解析变量，
    # 在这里被覆盖会导致未知键报错信息打印成 KEYS 的最后一项
    for _kk in $KEYS; do
        [[ "$_kk" == "$1" ]] && return 0
    done
    return 1
}

# 存在性探测：严格复刻 turbo-charge 二进制自身的节点集合，
# 输出「功能级」可用性标记，前端据此灰化。
#
# 候选名单不是猜的，来自对随包分发的 common/turbo-charge 做 strings 提取的实测结果：
#   电流：正则 ".*/constant_charge_current_max$|.*/fast_charge_current$|.*/thermal_input_current$"
#         以及独立的第二条正则 ".*/thermal_input_current_limit$"
#   开关：battery/charging_enabled、battery/battery_charging_enabled、battery/input_suspend、
#         qcom-battery/restricted_charging、qcom-battery/restrict_chg
# 纪律：只探测二进制真正会读写的节点，二进制没用的一律不列
# （例如 qcom-battery/restrict_cur、battery/constant_charge_current 本机虽存在，
#   但二进制不会碰它们，列进来会把「其实无效」的项显示成可用）。
PS=/sys/class/power_supply
QB=/sys/class/qcom-battery

probe() {
    p() { [[ -e "$1" ]] && echo "$2=1" || echo "$2=0"; }

    echo "probe_schema=2"

    # 温度源：遍历 $PS/*/temp（对应二进制内嵌的 "%s/temp"）
    t_ok=0; t_hit=
    for f in $PS/*/temp; do
        [[ -f "$f" ]] && { t_ok=1; [[ -z "$t_hit" ]] && t_hit=$f; }
    done
    echo "node_any_temp=$t_ok"
    [[ -n "$t_hit" ]] && echo "temp_node=$t_hit"

    # 电流控制节点：上面两条正则能命中的全部 4 个文件名
    c_ok=0; c_hit=
    for n in constant_charge_current_max fast_charge_current \
             thermal_input_current thermal_input_current_limit; do
        for d in $PS/*; do
            f=$d/$n
            [[ -f "$f" ]] && { c_ok=1; [[ -z "$c_hit" ]] && c_hit=$f; }
        done
    done
    echo "node_current=$c_ok"
    [[ -n "$c_hit" ]] && echo "current_node=$c_hit"
    # 只读节点写了也不生效，额外给一条诊断（不参与灰化，避免与二进制行为不一致）
    [[ -n "$c_hit" ]] && echo "current_writable=$([[ -w "$c_hit" ]] && echo 1 || echo 0)"

    # 暂停充电开关：前 4 个是二进制运行日志（log.txt「已知暂停充电文件」）实测确认的；
    # qcom-battery/restrict_chg 只在二进制 strings 里出现、未出现在运行时清单，
    # 因此仅作兜底（避免只有短名的机型被误灰化），并标记 kind=suspect 供前端提示。
    s_ok=0; s_hit=; s_kind=
    for f in $PS/battery/charging_enabled \
             $PS/battery/battery_charging_enabled \
             $PS/battery/input_suspend \
             $QB/restricted_charging; do
        [[ -f "$f" ]] && { s_ok=1; [[ -z "$s_hit" ]] && { s_hit=$f; s_kind=verified; }; }
    done
    if [[ -z "$s_hit" && -f "$QB/restrict_chg" ]]; then
        s_ok=1; s_hit=$QB/restrict_chg; s_kind=suspect
    fi
    echo "node_charge_switch=$s_ok"
    [[ -n "$s_hit" ]] && echo "switch_node=$s_hit"
    [[ -n "$s_hit" ]] && echo "switch_node_kind=$s_kind"
    [[ -n "$s_hit" ]] && echo "switch_writable=$([[ -w "$s_hit" ]] && echo 1 || echo 0)"

    p /sys/class/power_supply/battery/step_charging_enabled node_step_charging
    p /sys/class/power_supply/battery/temp                  node_battery_temp
    p /sys/class/power_supply/battery/status                node_status
    p /sys/class/power_supply/battery/capacity              node_capacity
    p /sys/class/power_supply/battery/current_now           node_current_now
    p /sys/class/power_supply/usb/input_current_limit       node_usb_input_limit

    # 功能级结论（与配置项一一对应）
    echo "feat_cycle=1"
    echo "feat_force_temp=$([[ $t_ok -eq 1 ]] && echo 1 || echo 0)"
    echo "feat_current=$c_ok"
    echo "feat_temp_ctrl=$([[ $c_ok -eq 1 && $t_ok -eq 1 ]] && echo 1 || echo 0)"
    echo "feat_recharge_temp=$([[ $c_ok -eq 1 && $t_ok -eq 1 ]] && echo 1 || echo 0)"
    echo "feat_step=$([[ -f /sys/class/power_supply/battery/step_charging_enabled ]] && echo 1 || echo 0)"
    echo "feat_power_ctrl=$s_ok"
    echo "feat_bypass=$c_ok"
}

# 注意：Android 的 /system/bin/sh (mksh) 不支持 [[ =~ ]]；
# 且 (( )) 是 32 位有符号运算，2147483648 会溢出成负数从而绕过上限检查，
# 所以上界一律用「去前导零后的字符串长度 + 等长字典序」来比较，不走算术。
is_int() {
    local v=$1
    case "$v" in ''|*[!0-9]*) return 1 ;; esac
    # 拒绝前导零（0 除外）：避免主程序按八进制解析或产生歧义
    if [[ "$v" == 0* && ${#v} -gt 1 ]]; then return 1; fi
    if (( ${#v} < 10 )); then return 0; fi
    if (( ${#v} == 10 )) && [[ "$v" < "2147483648" ]]; then return 0; fi
    return 1
}

# ---------- 零 fork 读取原语（高频轮询专用） ----------
# 旧实现每读一个字段要 `cat file | tr -d ...`，一次 status 约 30 个进程；
# 1s 轮询等于每秒 30 次 fork+exec，中低端机上肉眼可见地卡。
# r1 用 mksh 内建 read + 重定向读首行（sysfs 值都是单行数字），全程 0 extern。
# 结果放全局 RV，调用方直接 echo / 传给 fmt_temp —— 千万别写成 RV=$(r1 ...)，
# 那样等于把 fork 又加回来了。
RV=''
r1() { # r1 <主路径> [回退路径]
    RV=''
    { IFS= read -r RV <"$1"; } 2>/dev/null
    [[ -z $RV && -n "$2" ]] && { IFS= read -r RV <"$2"; } 2>/dev/null
    # 部分机型节点带 \r 或首尾空格（旧版靠 tr 剔除，新版对齐：裁首尾空白，
    # 内部空格保留——usb_type 这类值 kv 解析不受影响）；
    # 注意 read 在 EOF 无换行时返回非 0 但值有效，sysfs 全是这种文件，
    # 故判定一律看 RV 是否非空，绝不看 read 的返回码。
    [[ -n $RV ]] && RV=${RV#"${RV%%[![:space:]]*}"} && RV=${RV%"${RV##*[![:space:]]}"}
    [[ -z $RV ]] && return 1
    return 0
}
# 读一个数值字段并以 key=值 输出（读不到时输出 key= 空值，保持键齐全）
rd() { r1 "$1" "$2"; echo "$3=$RV"; }

# 各机型 power_supply 下的电池子目录名不统一（battery / BAT / Battery / battery_ac …），
# 这里按优先级挑一个真实存在的目录。结果写入全局 BD 而非 echo 捕获，
# 省掉调用方一次 $(...) fork。
BD=''
bat_dir() {
    BD=$PS/battery
    for d in $PS/battery $PS/BAT $PS/Battery $PS/battery_ac; do
        [[ -d $d ]] && { BD=$d; return 0; }
    done
    for d in $PS/*/; do
        [[ -f ${d%/}/capacity ]] && { BD=${d%/}; return 0; }
    done
    return 0
}
# 温度原始值：优先电池目录，取不到再遍历 $PS/*/temp。
# 必须与 probe() 的 t_hit 使用同一套查找范围，否则会出现
# 「探测判定温度可用、状态栏却显示 -」的自相矛盾（非 battery 命名机型必然踩到）。
# 结果放全局 RT。零 fork。
RT=''
rt_read() {
    RT=''
    r1 "$1/temp" && { RT=$RV; return 0; }
    for f in $PS/*/temp; do
        r1 "$f" && { RT=$RV; return 0; }
    done
    return 1
}
# 温度单位自适应。各机型 power_supply/*/temp 的刻度并不统一，常见三种：
#   0.1℃：324   => 32.4℃   （高通及多数机型）
#   1℃  ：32    => 32.0℃   （部分联发科/三星/内核原生驱动）
#   mK  ：32400 => 32.4℃   （mainline 电源框架，某些机型）
# 判定阈值：>=10000 视为 mK；>=100 视为 0.1℃；否则视为 1℃。
# 内部统一折算成「0.1℃ 整数」再判界，避免只比整数部分导致 1201(=120.1℃) 漏判。
# 允许负值（严寒地区电池会报 -20 之类），合理区间取 -40.0℃ ~ 120.0℃；
# 超出即判为刻度未知——宁可不显示，也不给一个假的温度。
fmt_temp() {
    local s=$1 sign=0
    case "$s" in -*) sign=1; s=${s#-} ;; esac
    case "$s" in ''|*[!0-9]*) return 1 ;; esac
    (( ${#s} > 8 )) && return 1
    local v=$(( 10#$s )) t unit a e f pre=''
    if   (( v >= 10000 )); then t=$(( v / 100 )); unit="mK"
    elif (( v >= 100 ));   then t=$v;             unit="0.1C"
    else                        t=$(( v * 10 ));  unit="1C"
    fi
    (( sign == 1 )) && t=$(( 0 - t ))
    (( t > 1200 )) && return 1
    (( t < 0 - 400 )) && return 1
    if (( t < 0 )); then a=$(( 0 - t )); pre='-'; else a=$t; fi
    e=$(( a / 10 )); f=$(( a % 10 ))
    echo "temp_c=${pre}${e}.${f}"
    echo "temp_unit=$unit"
    return 0
}
# ---------- 轻量 status：高频轮询专用，全程零外部进程 ----------
# 只输出 hero 大瓦数与四张必备数值卡需要的字段（键名与 status 完全一致）。
# 刻意不含：pgrep 进程检查、lsattr 温控体检、conf_mtime 日期格式化、probe 节点扫描——
# 那些由低频的完整 status / 前端「重新检测」按钮负责。
# 注意：usb supply 目录名各机型差异大（usb / ucsi-source-psy-… / typec），
# 故一律带第二回退路径。
st() {
    bat_dir
    echo "battery_dir=$BD"
    rt_read "$BD"; echo "temp_raw=$RT"
    fmt_temp "$RT" || true
    rd "$BD/status"      ''                 chg_status
    rd "$BD/capacity"    ''                 capacity
    rd "$BD/voltage_now" ''                 voltage_uv
    rd "$BD/current_now" ''                 current_ua
    rd "$PS/usb/input_current_limit" "$BD/input_current_limit" usb_in_limit_ua
    rd "$PS/usb/input_current_max"   "$BD/input_current_max"   usb_in_limit_max_ua
    rd "$PS/usb/type"                "$PS/usbpc/type"          usb_type
    emit_fake_health lite
    echo "lite=1"
}

# 亮屏满血伪装状态 + 电池健康（+ 仅 full 时附带关断事件尾部）
# fake_state: fake_charge.sh 节流落盘(<300B)，整份前缀 fs_ 转发，前端 kv() 兼容；
# 健康: charge_full/charge_full_design/cycle_count，缺失输出空值前端显示 '-'；
# 事件: fake_events.log 末尾 8 行 → ev_0..，用 mksh 滚动缓冲整读（文件≤200行），
#       不用 tail/进程替换——保持 st 路径零 fork、且不依赖 mksh 的 <(...) 特性。
emit_fake_health() {
    if [[ -f $CONF_DIR/fake_state ]]; then
        while IFS='=' read -r _fk _fv; do
            [[ -n $_fk ]] && echo "fs_$_fk=$_fv"
        done < $CONF_DIR/fake_state
    fi
    local _hd="$BD"
    r1 "$_hd/charge_full_design";  [[ -z $RV ]] && r1 "$_hd/charge_full_design_backup"
    echo "cfd=$RV"
    rd "$_hd/charge_full"    '' charge_full
    rd "$_hd/cycle_count"    '' cycle_count
    [[ "$1" == lite ]] && return 0
    local _e0='' _e1='' _e2='' _e3='' _e4='' _e5='' _e6='' _e7='' _ln
    if [[ -f $CONF_DIR/fake_events.log ]]; then
        while IFS= read -r _ln; do
            [[ -z $_ln ]] && continue
            _e0=$_e1; _e1=$_e2; _e2=$_e3; _e3=$_e4; _e4=$_e5; _e5=$_e6; _e6=$_e7; _e7=$_ln
        done < $CONF_DIR/fake_events.log
    fi
    [[ -n $_e0 ]] && echo "ev_0=$_e0"
    [[ -n $_e1 ]] && echo "ev_1=$_e1"
    [[ -n $_e2 ]] && echo "ev_2=$_e2"
    [[ -n $_e3 ]] && echo "ev_3=$_e3"
    [[ -n $_e4 ]] && echo "ev_4=$_e4"
    [[ -n $_e5 ]] && echo "ev_5=$_e5"
    [[ -n $_e6 ]] && echo "ev_6=$_e6"
    [[ -n $_e7 ]] && echo "ev_7=$_e7"
    return 0
}

status() {
    echo "ts=$(date '+%Y-%m-%d %H:%M:%S')"
    bat_dir
    echo "battery_dir=$BD"
    rt_read "$BD"
    echo "temp_raw=${RT}"
    fmt_temp "${RT}" || true
    rd "$BD/status"      ''                 chg_status
    rd "$BD/capacity"    ''                 capacity
    rd "$BD/voltage_now" ''                 voltage_uv
    rd "$BD/current_now" ''                 current_ua
    rd "$PS/usb/input_current_limit" "$BD/input_current_limit" usb_in_limit_ua
    rd "$PS/usb/input_current_max"   "$BD/input_current_max"   usb_in_limit_max_ua
    rd "$PS/usb/type"                "$PS/usbpc/type"          usb_type
    emit_fake_health
    pid=$(pgrep -f "$MODDIR/turbo-charge" | head -1)
    [[ -z "$pid" ]] && pid=$(pgrep -f turbo-charge | head -1)
    echo "proc_pid=${pid:-none}"
    echo "thermal_dir=$([[ -d $THERMAL ]] && echo yes || echo no)"
    # ！严重修正：这里绝不能再做 touch/rm 写入自检。
    # /data/vendor/thermal/config 是厂商温控策略目录，mi_thermald 等守护进程
    # 用 inotify 监听该目录，文件增删会触发策略热重载并可能退回保守档
    # （实测会把 qcom-battery/restrict_cur 锁死在 1000000，充电明显变慢）。
    # 而 status 是前端 4 秒轮询的，等于持续骚扰厂商温控。改为纯只读推断。
    if [[ -d $THERMAL/config ]]; then
        # 注意：不要按固定位置截取属性串（不同内核/e2fsprogs 的位序不同，
        # 截前 10 位可能漏掉 immutable 的 i），这里取完整标志串后用大小写敏感的 *i* 判定。
        # 大写 I 是 casefold，不是 immutable，用小写匹配可自然区分。
        a=$(lsattr -d $THERMAL/config 2>/dev/null | awk '{print $1}')
        echo "verify_thermal_attr=${a:-unknown}"
        # 只读推断可写性：看锁定位 + 目录属组权限，不产生任何写入
        case "$a" in
            *i*) echo "verify_thermal_writable=0" ;;
            "")  echo "verify_thermal_writable=2" ;;
            *)   echo "verify_thermal_writable=1" ;;
        esac
    fi
    # conf_mtime：date -r 并非所有 toybox 都支持，失败时退回 stat
    mt=$(date -r "$CONF" '+%Y-%m-%d %H:%M:%S' 2>/dev/null)
    [[ -z "$mt" ]] && mt=$(stat -c '%y' "$CONF" 2>/dev/null | cut -c1-19)
    echo "conf_mtime=${mt}"
    # probe 含大量 glob/stat,已从 1s 轻量 st 中移出；完整 status（5s 轮询/手动重测）保留
    probe
}

read_conf() {
    [[ -f $CONF ]] || { echo 'ERR=配置文件不存在'; exit 1; }
    echo "CONF_B64=$(base64 $CONF 2>/dev/null | tr -d '\n')"
}

read_bypass() {
    [[ -f $BYPASS ]] || { echo 'BYPASS_B64='; exit 0; }
    echo "BYPASS_B64=$(base64 $BYPASS 2>/dev/null | tr -d '\n')"
}

log_tail() {
    n=${1:-120}
    [[ -f $LOG ]] || { echo '(日志文件不存在)'; exit 0; }
    tail -n $n "$LOG" 2>/dev/null
}

# Store timestamped configuration backups while retaining the previous .operit-bak too.
backup_config() {
    [[ -f $CONF ]] || { echo 'ERR=配置文件不存在'; return 1; }
    dir=$CONF_DIR/backups
    mkdir -p "$dir" || { echo 'ERR=无法创建备份目录'; return 1; }
    stamp=$(date '+%Y%m%d-%H%M%S' 2>/dev/null)
    [[ -n $stamp ]] || stamp=$(date '+%s')
    dest=$dir/option-$stamp.txt
    cp -p "$CONF" "$dest" || { echo 'ERR=配置备份失败'; return 1; }
    chmod 0600 "$dest" 2>/dev/null
    # Keep newest 20 snapshots; filenames are generated internally.
    ls -1t "$dir"/option-*.txt 2>/dev/null | awk 'NR>20' | while IFS= read -r f; do rm -f "$f"; done
    echo "BACKUP=$dest"
}

backup_list() {
    dir=$CONF_DIR/backups
    [[ -d $dir ]] || { echo 'BACKUP_COUNT=0'; return 0; }
    n=0
    while IFS= read -r f; do
        [[ -f $f ]] || continue
        n=$((n+1)); echo "backup_$n=$(basename "$f")"
    done <<EOF
$(ls -1t "$dir"/option-*.txt 2>/dev/null)
EOF
    echo "BACKUP_COUNT=$n"
}

restore_backup() {
    name=$1
    case "$name" in option-[0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9]-[0-9][0-9][0-9][0-9][0-9][0-9].txt) ;; *) echo 'ERR=备份名称无效'; return 1;; esac
    src=$CONF_DIR/backups/$name
    [[ -f $src ]] || { echo 'ERR=备份文件不存在'; return 1; }
    backup_config >/dev/null || return 1
    tmp=$CONF_DIR/.option.restore.tmp
    cp "$src" "$tmp" || { rm -f "$tmp"; echo 'ERR=复制备份失败'; return 1; }
    mv -f "$tmp" "$CONF" || { rm -f "$tmp"; echo 'ERR=恢复配置失败'; return 1; }
    chmod 0777 "$CONF" 2>/dev/null; chown 0:0 "$CONF" 2>/dev/null
    echo "OK=已恢复 $(basename "$src")；恢复前配置已自动备份"
}

freepps_status() {
    f=$CONF_DIR/ps/free
    v=$(tr -d '[:space:]' < "$f" 2>/dev/null)
    [[ "$v" == 1 ]] && echo 'pps_enabled=1' || echo 'pps_enabled=0'
    echo "pps_state_file=$f"
    [[ -f $f ]] && echo "pps_state_value=${v:-empty}" || echo 'pps_state_value=missing'
    if pgrep -f "$MODDIR/freepps" >/dev/null 2>&1; then echo 'pps_process=running'; else echo 'pps_process=stopped'; fi
    for n in /sys/class/qcom-battery/pd_verifed /sys/class/Charging_Adapter/pd_adapter/usbpd_verifed; do
        k=$(basename "$n"); [[ -e $n ]] && echo "pps_node_${k}=present" || echo "pps_node_${k}=missing"
        [[ -e $n ]] && echo "pps_node_${k}_writable=$([[ -w $n ]] && echo yes || echo no)"
    done
    if [[ -r $MODDIR/module.prop ]]; then
        d=$(grep '^description=' "$MODDIR/module.prop" | head -1 | cut -d= -f2-)
        echo "pps_module_description=${d:-missing}"
    fi
}

diagnose() {
    echo 'diag_schema=1'
    for n in /sys/class/power_supply/battery/temp /sys/class/power_supply/battery/status \
      /sys/class/power_supply/battery/step_charging_enabled \
      /sys/class/qcom-battery/pd_verifed \
      /sys/class/Charging_Adapter/pd_adapter/usbpd_verifed; do
        key=$(echo "$n" | tr '/-' '__')
        [[ -e $n ]] && val=present || val=missing
        [[ -e $n && -w $n ]] && val="$val,writable" || [[ -e $n ]] && val="$val,readonly"
        echo "diag_${key}=$val"
    done
    echo "diag_thermal_dir=$([[ -d /data/vendor/thermal ]] && echo present || echo missing)"
    echo "diag_webui_helper=$([[ -x $MODDIR/webui_helper.sh ]] && echo executable || echo unavailable)"
    freepps_status
}

do_set() {
    key=$1; val=$2
    known_key "$key" || { echo "ERR=未知配置项: $key"; exit 1; }
    # FAKE_ZONES 字符串分支：auto 或 逗号分隔的纯数字编号列表(≤12个)
    if [[ "$key" == FAKE_ZONES ]]; then
        case "$val" in
            auto) : ;;
            ''|*[!0-9,]*) echo "ERR=FAKE_ZONES 只能是 auto 或逗号分隔的数字编号"; exit 1 ;;
        esac
        [[ ${#val} -gt 47 ]] && { echo "ERR=FAKE_ZONES 过长"; exit 1; }
        [[ -f $CONF ]] || { echo "ERR=配置文件不存在"; exit 1; }
        cp -af "$CONF" "$CONF.operit-bak" 2>/dev/null
        backup_config >/dev/null
        if grep -q "^${key}=" "$CONF" 2>/dev/null; then
            sed -i "s|^${key}=.*|${key}=${val}|" "$CONF"
        else
            echo "${key}=${val}" >> "$CONF"
        fi
        echo "OK=$key=$val"
        return 0
    fi
    is_int "$val" || { echo "ERR=$key 必须是 0..2147483647 的整数"; exit 1; }
    set -- $(range_of "$key"); min=$1; max=$2
    # is_int 已保证 val <= 2147483647，且 min/max 均为十进制，算术比较不会溢出
    if (( 10#$val < 10#$min || 10#$val > 10#$max )); then
        echo "ERR=$key 允许范围 $min..$max"; exit 1
    fi
    [[ -f $CONF ]] || { echo "ERR=配置文件不存在"; exit 1; }
    cp -af "$CONF" "$CONF.operit-bak" 2>/dev/null
    backup_config >/dev/null
    if grep -q "^${key}=" "$CONF" 2>/dev/null; then
        sed -i "s|^${key}=.*|${key}=${val}|" "$CONF"
    else
        echo "${key}=${val}" >> "$CONF"
    fi
    echo "OK=$key=$val"
    # 逻辑体检：只提示，不阻止
    gv() { grep "^$1=" "$CONF" 2>/dev/null | head -1 | sed 's/^.*=//'; }
    tm=$(gv TEMP_MAX); rt=$(gv RECHARGE_TEMP)
    if [[ -n "$tm" && -n "$rt" ]] && (( rt >= tm )); then
        echo "WARN=RECHARGE_TEMP($rt) 应小于 TEMP_MAX($tm)，否则限流后难以恢复快充"
    fi
    cs=$(gv CHARGE_STOP); c1=$(gv CHARGE_START)
    if [[ -n "$cs" && -n "$c1" ]] && (( c1 >= cs )); then
        echo "WARN=CHARGE_START($c1) 应小于 CHARGE_STOP($cs)"
    fi
    ft=$(gv FORCE_TEMP)
    if [[ "$ft" == "1" ]]; then
        echo "WARN=FORCE_TEMP=1 会把电池温度伪装成 28℃，厂商温控可能被绕过；本模块定位为保留厂商温控配置，建议设为非 1"
    fi
}

write_conf() {
    b64=$1
    [[ -n "$b64" ]] || { echo 'ERR=空内容'; exit 1; }
    tmp=$CONF_DIR/.option.webui.tmp
    printf '%s' "$b64" | base64 -d > "$tmp" 2>/dev/null
    [[ -s $tmp ]] || { echo 'ERR=解码失败或内容为空'; rm $tmp 2>/dev/null; exit 1; }
    # 校验：所有 KEY=VALUE 必须是白名单内的整数且在允许范围内；其余行按注释原样保留
    while IFS='=' read -r k v; do
        case "$k" in [A-Z]*) ;; *) continue ;; esac
        case "$k" in *[!A-Z_0-9]*) continue ;; esac
        known_key "$k" || { echo "ERR=未知配置项 $k"; rm $tmp 2>/dev/null; exit 1; }
        # FAKE_ZONES 字符串键走专门校验，其余必须整数
        if [[ "$k" == FAKE_ZONES ]]; then
            case "$v" in
                auto) : ;;
                ''|*[!0-9,]*) echo "ERR=FAKE_ZONES 非法取值: $v"; rm $tmp 2>/dev/null; exit 1 ;;
            esac
            continue
        fi
        is_int "$v" || { echo "ERR=$k 非法取值: $v"; rm $tmp 2>/dev/null; exit 1; }
        set -- $(range_of "$k")
        # is_int 已保证 v<=2147483647，此处算术比较不会溢出
        if (( 10#$v < 10#$1 || 10#$v > 10#$2 )); then
            echo "ERR=$k 允许范围 $1..$2，收到 $v"; rm $tmp 2>/dev/null; exit 1
        fi
    done < "$tmp"
    if [[ -f $CONF ]]; then
        n=$(grep -c '^[A-Z][A-Z_0-9]*=' "$tmp")
        [[ $n -lt 8 ]] && { echo "ERR=有效配置行过少($n)，已放弃写入以免损坏配置"; rm $tmp 2>/dev/null; exit 1; }
        cp -af "$CONF" "$CONF.operit-bak" 2>/dev/null
        backup_config >/dev/null
    fi
    mv -f "$tmp" "$CONF"
    chmod 0777 "$CONF" 2>/dev/null
    chown 0:0 "$CONF" 2>/dev/null
    echo "OK=已写入 $(grep -c '^[A-Z][A-Z_0-9]*=' "$CONF") 项配置，实时生效"
}

write_bypass() {
    printf '%s' "$1" | base64 -d > "$BYPASS" 2>/dev/null
    chmod 0777 "$BYPASS" 2>/dev/null
    chown 0:0 "$BYPASS" 2>/dev/null
    echo "OK=旁路供电列表已更新"
}

freepps_toggle() {
    sh "$MODDIR/action.sh"
}

unlock_thermal() {
    [[ -d $THERMAL ]] || { echo 'ERR=/data/vendor/thermal 不存在'; exit 1; }
    # ！不要往这个目录里写任何文件：厂商 mi_thermald 用 inotify 监听 config/，
    # 出现非 *.conf 文件或文件增删会触发策略热重载，实测会把充电输入电流锁到 1A。
    # 这里只做「有 i 位才解锁」，没有 i 位就完全不碰。
    local a
    for d in $THERMAL $THERMAL/config; do
        [[ -d $d ]] || continue
        a=$(lsattr -d "$d" 2>/dev/null | awk '{print $1}')
        case "$a" in
            *i*) chattr -i "$d" 2>/dev/null ;;
        esac
    done
    a=$(lsattr -d $THERMAL/config 2>/dev/null | awk '{print $1}')
    echo "attr=${a:-unknown}"
    case "$a" in
        "")  echo 'WARN=无法读取目录属性（SELinux 限制），未做任何修改' ;;
        *i*) echo 'ERR=仍被 chattr +i 锁定，请在恢复模式/其他 root 工具中解锁' ;;
        *)   echo 'OK=温控策略目录未被锁定（无需解锁，也未写入任何文件）' ;;
    esac
}

# ---------- 真·旁路供电 能力检测（纯只读） ----------
# 纪律与温控目录体检一致：只"看"，绝不写。
# 节点名单不预置任何"听说存在"的路径，只按名字语义扫描本机
# /sys/class/power_supply/<supply>/ 下的 *bypass* 与 charge_done*，
# 如实报告 存在/可写/当前值。注意：
#   1) power_supply 子目录本身是符号链接，必须用 shell glob 逐层展开；
#      直接 find 不跟随这些链接，会漏掉全部节点；
#   2) 匹配到 ≠ 语义已验证（可能是厂商私有位），前端统一标注"待验证"；
#   3) 本函数全程不写任何 sysfs 节点，对充电行为零影响。
# verdict:
#   native_candidate — 至少 1 个可写节点（疑似可控，待验证）
#   info_only        — 只有只读节点（仅状态位，不可控）
#   none             — 未发现任何匹配（真旁路不可用，回退伪旁路 500mA 方案）
bypass_probe() {
    echo "bp_schema=1"
    local i=0 cnt=0 wfound=0 rfound=0 d f v w
    for d in $PS/*/; do
        for f in "$d"*[bB]ypass* "$d"charge_done*; do
            [[ $i -ge 12 ]] && break
            [[ -f "$f" ]] || continue
            v=$(tr -d ' \n\r' < "$f" 2>/dev/null)
            w=$([[ -w "$f" ]] && echo 1 || echo 0)
            echo "bp_${i}_path=$f"
            echo "bp_${i}_w=$w"
            [[ -n "$v" ]] && echo "bp_${i}_val=$v"
            if [[ "$w" == 1 ]]; then wfound=1; else rfound=1; fi
            i=$((i+1))
        done
        [[ $i -ge 12 ]] && break
    done
    cnt=$i
    echo "bp_count=$cnt"
    if [[ $wfound -eq 1 ]]; then
        echo "bp_verdict=native_candidate"
    elif [[ $rfound -eq 1 ]]; then
        echo "bp_verdict=info_only"
    else
        echo "bp_verdict=none"
    fi
}

action=$1
shift 2>/dev/null
case "$action" in
    status)          status ;;
    st)              st ;;
    bp)              bypass_probe ;;
    read)            read_conf ;;
    read_bypass)     read_bypass ;;
    log)             log_tail "$1" ;;
    set)             do_set "$1" "$2" ;;
    write)           write_conf "$1" ;;
    write_bypass)    write_bypass "$1" ;;
    freepps_toggle)  freepps_toggle ;;
    freepps_status)  freepps_status ;;
    diagnose)        diagnose ;;
    backup_now)      backup_config ;;
    backup_list)     backup_list ;;
    restore_backup)  restore_backup "$1" ;;
    unlock)          unlock_thermal ;;
    probe)           probe ;;
    *)               echo "ERR=未知动作: $action" ; exit 1 ;;
esac
exit 0
