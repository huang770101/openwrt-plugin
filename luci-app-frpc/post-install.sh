#!/bin/sh
# luci-app-frpc 装后脚本：重启权限网关让 ACL 生效，清 LuCI 菜单缓存，
# 并清掉 rpcd 登录会话——旧会话里的权限快照是登录时固化的，不清的话
# 浏览器要重启整机才能拿到新权限（提示重新登录一次即可）。
[ -x /etc/init.d/rpcd ] && /etc/init.d/rpcd restart >/dev/null 2>&1
rm -f /tmp/run/rpcd/sessions/* >/dev/null 2>&1
rm -f /tmp/luci-indexcache*.json >/dev/null 2>&1
exit 0
