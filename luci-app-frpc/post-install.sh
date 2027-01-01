#!/bin/sh
# luci-app-frpc 装后脚本：重启权限网关让 ACL 生效，并清 LuCI 菜单缓存
[ -x /etc/init.d/rpcd ] && /etc/init.d/rpcd restart >/dev/null 2>&1
rm -f /tmp/luci-indexcache*.json >/dev/null 2>&1
exit 0
