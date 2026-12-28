#!/system/bin/sh

# FreePPS 手动开关：KernelSU / APatch / Magisk 模块详情页的“操作”按钮会调用此脚本。
MODDIR=${0%/*}
FREE_FILE=/data/adb/turbo-charge/ps/free

update_prop_status() {
    _path=$1
    _status=$2
    [ -f "$_path" ] || return 0
    _tmp="$_path.action.tmp"
    awk -v status="$_status" '
        /^description=/ {
            sub(/^description=\[[^]]*\][[:space:]]*/, "description=")
            print "description=" status " " substr($0, 13)
            next
        }
        { print }
    ' "$_path" > "$_tmp" 2>/dev/null && mv -f "$_tmp" "$_path"
    rm -f "$_tmp" 2>/dev/null
}

mkdir -p /data/adb/turbo-charge 2>/dev/null
if [ ! -f "$FREE_FILE" ]; then
    printf '1' > "$FREE_FILE"
fi

FREE_VALUE=$(tr -d '[:space:]' < "$FREE_FILE" 2>/dev/null)
if [ "$FREE_VALUE" = "1" ]; then
    printf '0' > "$FREE_FILE"
    update_prop_status "$MODDIR/module.prop" '[⏸️PPS已暂停💤]'
    update_prop_status /data/adb/turbo-charge/ps/module.prop '[⏸️PPS已暂停💤]'
    echo '⏸️PPS已暂停💤'
else
    printf '1' > "$FREE_FILE"
    update_prop_status "$MODDIR/module.prop" '[✅锁定PPS支持⚡]'
    update_prop_status /data/adb/turbo-charge/ps/module.prop '[✅锁定PPS支持⚡]'
    echo '✅锁定PPS支持⚡'
fi

exit 0
