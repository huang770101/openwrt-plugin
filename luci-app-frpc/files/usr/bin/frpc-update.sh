#!/bin/sh
# frpc 在线更新脚本 —— luci-app-frpc「更新」页专用
# 原理：查官网最新版 → 下载官方对应架构二进制 → 设备现场打包成正规 apk
#       → apk add 走包管理账本安装（新旧文件干净交接，账本一致）→ 重启
# 用法: frpc-update.sh check                输出当前/最新版本 JSON
#       frpc-update.sh worker               procd 托管执行（读 /tmp/frpc-update.json.req）
# 注意：不要用 file exec 直接跑 apply——rpcd 等 pipe EOF，任何后台子进程都会卡死通道
STATUS=/tmp/frpc-update.json
LOG=/tmp/frpc-update.log
API_URL=https://api.github.com/repos/fatedier/frp/releases/latest
APKTOOL=apk-tools-static-3.0.15-r0

set_status() { printf '{"step":"%s"}\n' "$1" > "$STATUS"; }
fail() { printf '{"error":"%s"}\n' "$1" > "$STATUS"; exit 0; }

ARCH=$(uname -m)
case "$ARCH" in
	x86_64)  GOARCH=amd64;  ALPARCH=x86_64;  APKARCH=x86_64 ;;
	aarch64) GOARCH=arm64;  ALPARCH=aarch64; APKARCH=aarch64_cortex-a53 ;;
	*) echo "{\"error\":\"arch $ARCH unsupported\"}"; exit 0 ;;
esac

CUR=$(/usr/bin/frpc -v 2>/dev/null)

get_latest() {
	curl -s --max-time 20 "$API_URL" | tr ',{' '\n\n' | sed -n 's/.*"tag_name": *"v\([^"]*\)".*/\1/p' | head -n1
}

ver_num() { printf '%s' "$1" | awk -F. '{printf "%d%06d%06d", $1, $2, $3}'; }

if [ "$1" = "check" ]; then
	LATEST=$(get_latest)
	if [ -z "$LATEST" ]; then
		echo '{"error":"查询官网失败，请检查网络"}'
		exit 0
	fi
	UPD=false
	[ "$(ver_num "$LATEST")" -gt "$(ver_num "${CUR:-0}")" ] && UPD=true
	printf '{"current":"%s","latest":"%s","update":%s}\n' "$CUR" "$LATEST" "$UPD"
	exit 0
fi

if [ "$1" = "worker" ]; then
	# procd 托管入口：读点火请求文件，跑完即退（退出码恒 0，避免 respawn 循环）
	REQ=/tmp/frpc-update.json.req
	VER=$(sed -n 's/.*"version" *: *"\([^"]*\)".*/\1/p' "$REQ" 2>/dev/null)
	rm -f "$REQ"
	: > "$LOG"
	exec >>"$LOG" 2>&1
	[ -z "$VER" ] && VER=$(get_latest)
	[ -z "$VER" ] && fail "获取版本失败"

	set_status download
	curl -sL --max-time 300 "https://github.com/fatedier/frp/releases/download/v${VER}/frp_${VER}_linux_${GOARCH}.tar.gz" -o /tmp/frp-dl.tgz || fail "下载官方包失败"
	tar -tzf /tmp/frp-dl.tgz >/dev/null 2>&1 || fail "下载损坏"

	set_status extract
	rm -rf /tmp/frp-dl && mkdir -p /tmp/frp-dl
	tar -xzf /tmp/frp-dl.tgz -C /tmp/frp-dl --strip-components=1 || fail "解压失败"
	[ -x /tmp/frp-dl/frpc ] || fail "包里没有 frpc"
	[ "$(/tmp/frp-dl/frpc -v 2>/dev/null)" = "$VER" ] || fail "版本号校验失败"

	set_status tool
	# 打包工具多镜像回退：国内镜像秒下，官方 CDN 兜底
	rm -f /tmp/apkt.tgz
	for MIRROR in https://mirrors.tuna.tsinghua.edu.cn/alpine https://mirrors.ustc.edu.cn/alpine https://mirrors.aliyun.com/alpine https://dl-cdn.alpinelinux.org/alpine; do
		curl -sL --max-time 60 "$MIRROR/v3.23/main/${ALPARCH}/${APKTOOL}.apk" -o /tmp/apkt.tgz \
			&& tar -tzf /tmp/apkt.tgz >/dev/null 2>&1 && break
		rm -f /tmp/apkt.tgz
	done
	[ -s /tmp/apkt.tgz ] || fail "apk 工具下载失败"
	rm -rf /tmp/apkt && mkdir -p /tmp/apkt
	tar -xzf /tmp/apkt.tgz -C /tmp/apkt sbin/apk.static || fail "apk 工具解压失败"
	[ -x /tmp/apkt/sbin/apk.static ] || fail "apk 工具不可用"

	set_status pack
	ROOT=/tmp/frpc-upgrade-root
	rm -rf "$ROOT"
	mkdir -p "$ROOT/usr/bin" "$ROOT/etc/init.d" "$ROOT/etc/config"
	# busybox 兼容复制（OpenWrt 无 install 命令）
	cp -p /tmp/frp-dl/frpc "$ROOT/usr/bin/frpc" || fail "暂存 frpc 失败"
	# init/config：现役文件优先；缺失（首装/受损）用 UI 包携带的模板兜底
	if [ -f /etc/init.d/frpc ]; then
		cp -p /etc/init.d/frpc "$ROOT/etc/init.d/frpc" || fail "暂存 init 失败"
	else
		cp -p /usr/share/frpc/init-template "$ROOT/etc/init.d/frpc" || fail "init 模板缺失"
	fi
	if [ -f /etc/config/frpc ]; then
		cp -p /etc/config/frpc "$ROOT/etc/config/frpc" || fail "暂存配置失败"
	else
		cp -p /usr/share/frpc/config-default "$ROOT/etc/config/frpc" || fail "config 模板缺失"
	fi
	chmod 755 "$ROOT/usr/bin/frpc" "$ROOT/etc/init.d/frpc"
	chmod 600 "$ROOT/etc/config/frpc"
	# 关卡：暂存不完整绝不打包，绝不安装
	[ -x "$ROOT/usr/bin/frpc" ] || fail "暂存不完整，中止安装"

	APKFILE=/tmp/frpc-${VER}.apk
	/tmp/apkt/sbin/apk.static mkpkg --no-xattrs --compat=3.0.0_pre2 -F "$ROOT" \
		-I name:frpc -I version:$VER -I arch:$APKARCH \
		-I "description:frp client (on-device update)" -I license:Apache-2.0 -I maintainer:family \
		-I url:https://github.com/fatedier/frp -o "$APKFILE" || fail "现场打包失败"
	[ -s "$APKFILE" ] || fail "打包产物为空"

	set_status install
	# 装前备份现役三件，坏了能救回来
	BK=/tmp/frpc-rollback
	rm -rf "$BK" && mkdir -p "$BK"
	[ -f /usr/bin/frpc ] && cp -p /usr/bin/frpc "$BK/frpc.bin"
	[ -f /etc/init.d/frpc ] && cp -p /etc/init.d/frpc "$BK/frpc.init"
	[ -f /etc/config/frpc ] && cp -p /etc/config/frpc "$BK/frpc.config"

	apk add --allow-untrusted "$APKFILE" || fail "apk 安装失败"

	# 装后校验：本体缺失或版本不对，立刻回滚
	NEWV=$(/usr/bin/frpc -v 2>/dev/null)
	if [ "$NEWV" != "$VER" ]; then
		apk del frpc >/dev/null 2>&1
		[ -f "$BK/frpc.bin" ] && cp -p "$BK/frpc.bin" /usr/bin/frpc && chmod 755 /usr/bin/frpc
		[ -f "$BK/frpc.init" ] && cp -p "$BK/frpc.init" /etc/init.d/frpc && chmod 755 /etc/init.d/frpc
		[ -f "$BK/frpc.config" ] && cp -p "$BK/frpc.config" /etc/config/frpc && chmod 600 /etc/config/frpc
		fail "安装校验失败已回滚"
	fi

	set_status restart
	pidof frpc >/dev/null 2>&1 && /etc/init.d/frpc restart
	NEWV=$(/usr/bin/frpc -v 2>/dev/null)
	printf '{"done":1,"version":"%s"}\n' "$NEWV" > "$STATUS"
	exit 0
fi

echo "usage: frpc-update.sh check | apply [版本号] bg"
