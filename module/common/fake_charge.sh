#!/system/bin/sh
# 亮屏满血充电: 温度伪装 + 真实温度关断保护 (基于实测: 伪装25℃→VIRTUAL 15℃→9A档51.8W)
# [v12] 热区自动发现(FAKE_ZONES=auto)、伪装状态实时落盘(WebUI 状态卡)、关断系统通知、温度刻度自适应
DIR=/data/adb/turbo-charge
CONF=$DIR/option.txt
FT=/data/vendor/thermal/ft_fake
STATE=$DIR/fake_state
EVLOG=$DIR/fake_events.log
FAKED=0
ZONES=""          # 本轮配置要求挂载的热区编号
BOUND=""          # 实际挂载成功的热区编号
ZTYPES=""         # 自动发现时匹配到的传感器类型名(状态卡展示)
CUT_CNT=0         # 累计过热关断次数(启动时从旧 state 恢复)
LAST_NT=0         # 上次通知时间戳(30s 冷却,防温度在阈值附近抖动刷屏)
LAST_ST=""        # 上次上报的 state:reason(变化才写,event 日志专用)
LAST_ARGS=""      # 上次落盘的指纹(节流:3s 循环不每次都写文件)
LB01=""           # 上次落盘的电池温度(0.1℃)
SEQ=0             # 循环计数,每 20 轮(约 1 分钟)强制补写一次

readdie(){ grep -a "^$1=" $CONF 2>/dev/null | tail -1 | cut -d= -f2 | tr -d ' \r'; }

# 温度刻度统一为 0.1℃：>=10000 视为 mK，>=100 视为 0.1℃，否则视为 1℃。
# 与 webui_helper.sh 的 fmt_temp 保持同一套规则，两边显示才一致。
norm01(){
  _v=$1
  [ -z "$_v" ] && return 1
  _neg=0; case "$_v" in -*) _neg=1; _v=${_v#-};; esac
  case "$_v" in ''|*[!0-9]*) return 1;; esac
  if [ "$_v" -ge 10000 ]; then _t=$((_v/100)); elif [ "$_v" -ge 100 ]; then _t=$_v; else _t=$((_v*10)); fi
  [ $_neg -eq 1 ] && _t=$((0-_t))
  echo $_t
}

# ---------- 热区自动发现 ----------
# 只挂能确定是「机身/中框温度」的 zone：先按精确名单（高通/小米常见虚拟热区类型，
# 与 customize.sh 的适配名单对齐），再用关键字兜底；CPU/GPU/电池自己的温度绝不挂
# （挂错=关掉真正的过温保护，比不挂严重得多，宁可漏挂）。最多 6 个。
detect_zones(){
  _z=""; _ty=""; _n=0
  for _p in /sys/devices/virtual/thermal/thermal_zone[0-9]*; do
    [ $_n -ge 6 ] && break
    [ -f "$_p/temp" ] && [ -f "$_p/type" ] || continue
    _id=${_p##*thermal_zone}
    case " $_z " in *" $_id "*) continue;; esac
    _t=$(tr -d ' :\r\n' < "$_p/type" 2>/dev/null)
    [ -z "$_t" ] && continue
    case "$_t" in
      lcd_therm|quiet_therm|conn_therm|modem_therm|wifi_therm|sys-ust|sys_ust|pa_therm*|\
      mtktsbtsnrpa|mtktsbtsmdpa|mtktsAP|modem-0-usr|modem1_wifi|ddr-usr|cwlan-usr|snow)
        _z="$_z $_id"; _ty="$_ty $_t"; _n=$((_n+1)); continue;;
    esac
    case "$_t" in
      *attery*|*CPU*|*cpu*|*GPU*|*gpu*|*tc8801*|*teorema*) continue;;
      *quiet*|*lcd*|*skin*|*frame*|*middle*|*gnss*|*conn*)
        _z="$_z $_id"; _ty="$_ty $_t"; _n=$((_n+1));;
    esac
  done
  ZONES=$(echo $_z | tr ' ' ',')
  ZTYPES=$(echo $_ty | tr ' ' ',')
}

evlog(){
  echo "$(date '+%m-%d %H:%M:%S') $*" >> $EVLOG 2>/dev/null
  # 事件日志只保尾 120 行(仅在状态变化时调用,开销可忽略)
  _c=$(wc -l < $EVLOG 2>/dev/null)
  [ "${_c:-0}" -gt 200 ] && tail -n 120 $EVLOG > $EVLOG.t 2>/dev/null && mv -f $EVLOG.t $EVLOG 2>/dev/null
}
notify(){
  _n=$(date +%s 2>/dev/null)
  [ -z "$_n" ] && _n=0
  [ $((_n-LAST_NT)) -lt 30 ] && return
  LAST_NT=$_n
  # Android 7+ 的通知接口；无图形界面环境里失败也无所谓
  cmd notification post -S bigtext -t "$1" turbo-charge "$2" >/dev/null 2>&1
}

write_state(){ # $1=state $2=reason $3=batt01 —— 节流:状态/计数/绑定变化、
  # 温度较上次落盘变化≥0.3℃、或每满 20 轮(约 1 分钟)才真正写文件；
  # 其余轮次直接返回,常驻循环几乎零开销(后台守护进程,省 fork=省电)
  SEQ=$((SEQ+1))
  _k="$1|$2|$CUT_CNT|$BOUND"
  _chg=0
  [ "$_k" != "$LAST_ARGS" ] && _chg=1
  if [ -n "$3" ]; then
    if [ -z "$LB01" ]; then _chg=1; else
      _d=$(($3-LB01)); [ $_d -lt 0 ] && _d=$((-_d))   # 与【上次落盘】温度比,≥0.3℃ 才写
      [ $_d -ge 3 ] && _chg=1
    fi
    LB01=$3
  fi
  LAST_ARGS="$_k"
  [ $((SEQ%20)) -eq 0 ] && _chg=1
  [ $_chg -eq 0 ] && return 0
  {
    echo "state=$1"
    echo "reason=$2"
    echo "fake_temp=${FT_T:-25}"
    echo "cutoff=${CU:-45}"
    echo "resume=${RE:-41}"
    echo "zones=${BOUND:-$ZONES}"
    echo "zone_types=$ZTYPES"
    echo "batt01=$3"
    echo "cutoffs=$CUT_CNT"
    echo "ts=$(date '+%m-%d %H:%M:%S')"
  } > $STATE.t 2>/dev/null && mv -f $STATE.t $STATE 2>/dev/null
  if [ "$1:$2" != "$LAST_ST" ]; then
    LAST_ST="$1:$2"
    evlog "state=$1.$2 batt01=$3 zones=${BOUND:-$ZONES} cutoffs=$CUT_CNT"
  fi
}

apply_fake(){
  printf '%s000' "${FT_T:-25}" > $FT 2>/dev/null || return 1
  chown system:system $FT 2>/dev/null
  chcon --reference=/data/vendor/thermal/thermal.dump $FT 2>/dev/null \
    || chcon --reference=/data/vendor/thermal $FT 2>/dev/null
  _ok=0; _b=""
  for _z in $(echo "$ZONES" | tr ',' ' '); do
    _tgt=/sys/devices/virtual/thermal/thermal_zone$_z/temp
    [ -f "$_tgt" ] || _tgt=/sys/class/thermal/thermal_zone$_z/temp
    [ -f "$_tgt" ] || continue
    mount --bind $FT "$_tgt" 2>/dev/null && { _ok=$((_ok+1)); _b="$_b $_z"; }
  done
  [ $_ok -eq 0 ] && { rm -f $FT; return 1; }
  BOUND=$(echo $_b | tr ' ' ',')
  kill $(pidof mi_thermald) 2>/dev/null
  FAKED=1
}
remove_fake(){
  for _z in $(echo "${BOUND:-$ZONES}" | tr ',' ' '); do
    umount -l /sys/devices/virtual/thermal/thermal_zone$_z/temp 2>/dev/null
    umount -l /sys/class/thermal/thermal_zone$_z/temp 2>/dev/null
  done
  kill $(pidof mi_thermald) 2>/dev/null
  rm -f $FT
  BOUND=""
  FAKED=0
}

# 启动时:恢复历史关断计数；FAKE_ZONES=auto 时先发现一轮
PREV_C=$(grep -a '^cutoffs=' $STATE 2>/dev/null | tail -1 | cut -d= -f2)
case "${PREV_C:-}" in ''|*[!0-9]*) ;; *) CUT_CNT=$PREV_C;; esac
ZF=$(readdie FAKE_ZONES); ZF=${ZF:-auto}
ZF=$(echo "$ZF" | tr ',' ' ')
if [ "$ZF" = "auto" ] || [ -z "$ZF" ]; then
  detect_zones
  [ -z "$ZONES" ] && evlog "zone autodetect found nothing; 请在 option.txt 把 FAKE_ZONES 写成手工编号(如 64,66,59)"
else
  ZONES=$(echo $ZF | tr ' ' ',')
fi

while true; do
  sleep 3
  FT_T=$(readdie FAKE_TEMP); FT_T=${FT_T:-25}
  CU=$(readdie FAKE_CUTOFF); CU=${CU:-45}
  RE=$(readdie FAKE_RESUME); RE=${RE:-41}
  [ -z "$CU" ] && CU=45; [ -z "$RE" ] && RE=41
  [ "$RE" -ge "$CU" ] && RE=$((CU-4))
  # FAKE_ZONES 配置变化时热重载（auto→名单互换也生效）
  _zf=$(readdie FAKE_ZONES); _zf=${_zf:-auto}
  if [ "$(echo $_zf | tr ',' ' ')" != "$ZF" ]; then
    ZF=$(echo $_zf | tr ',' ' ')
    if [ "$ZF" = "auto" ] || [ -z "$ZF" ]; then detect_zones; else ZONES=$(echo $ZF | tr ' ' ','); ZTYPES=""; fi
    [ $FAKED -eq 1 ] && remove_fake
  fi
  _online=""
  for _s in usb typec ucsi-source-psy-mdss_dwc3 wireless; do
    _o=$(cat /sys/class/power_supply/$_s/online 2>/dev/null | tr -d ' \r')
    [ "$_o" = "1" ] && _online=1 && break
  done
  _b01=$(norm01 "$(cat /sys/class/power_supply/battery/temp 2>/dev/null)")
  # 关闭/拔线/没配好热区 → 摘除
  if [ "$FT_T" = "0" ] || [ -z "$ZONES" ]; then
    [ $FAKED -eq 1 ] && remove_fake
    write_state off $([ "$FT_T" = "0" ] && echo disabled || echo no_zone) "${_b01:-}"
    continue
  fi
  if [ "$_online" != "1" ]; then
    [ $FAKED -eq 1 ] && remove_fake
    write_state off unplug "${_b01:-}"
    continue
  fi
  # 过热关断: 真实电池温度到阈值 → 立即还原 + 通知
  if [ $FAKED -eq 1 ] && [ -n "$_b01" ] && [ "$_b01" -ge $((CU*10)) ]; then
    remove_fake
    CUT_CNT=$((CUT_CNT+1))
    write_state off hot "${_b01:-}"
    notify "充电伪装已关断" "电池 $((_b01/10)).$((_b01%10))℃ 达到过热保护阈值 ${CU}℃，已恢复真实温度与厂商温控"
    continue
  fi
  # 恢复: 充电中且真实温度≤恢复阈值 → 开启伪装
  if [ $FAKED -eq 0 ] && [ -n "$_b01" ] && [ "$_b01" -le $((RE*10)) ]; then
    if apply_fake; then
      write_state on active "${_b01:-}"
      notify "满血充电已开启" "伪装 ${FT_T}℃ · 已挂载热区 ${BOUND}，功率将回到最大档"
    else
      write_state off mount_fail "${_b01:-}"
    fi
    continue
  fi
  # 稳态:每轮按当前实际状态落盘(节流)。不能用 A && B || C ——
  # write_state 内部 if 测试返回非 0 会串到 || 分支,把 on 误写成 off wait。
  if [ $FAKED -eq 1 ]; then
    write_state on active "${_b01:-}"
  else
    write_state off wait "${_b01:-}"
  fi
done
