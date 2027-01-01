#!/bin/bash
# openwrt-plugin 插件库 · frpc 一键编译脚本（主人指定方式：本机直接编译）
# 流程：自动取官方最新版源码（或指定版本）→ 解析 go.mod 自动装 Go →
#       双架构编译 → 套服务壳 → mkpkg → 签名 → 编 UI（含定制）→ 发 GitHub Release
# 用法: scripts/build-frpc.sh [版本号]     缺省=自动取 frp 官方最新版
# 依赖（113 已具备）: curl python3 /tmp/apktool/sbin/apk.static（丢了按 SOP 重下）
set -e
REPODIR="$(cd "$(dirname "$0")/.." && pwd)"      # 项目根
REPO=huang770101/openwrt-plugin                   # 发布仓库（插件库自己的 Release）
KEY=/root/ops/apk-sign/xiaolongnv.pem             # 私钥只存本机
SHELLDIR=$REPODIR/luci-app-frpc/shell
UIROOT=$REPODIR/luci-app-frpc/files
DIST=$REPODIR/dist
WORK=/tmp/frpsrc-build
APKTOOL=/tmp/apktool/sbin/apk.static
TOKEN=$(cat /root/ops/.github_token)
mkdir -p "$DIST" "$WORK"

# ---------- 1. 版本号 ----------
VER=""
for a in "$@"; do VER="$a"; done
if [ -z "$VER" ]; then
  VER=$(curl -s https://api.github.com/repos/fatedier/frp/releases/latest | python3 -c "import json,sys; print(json.load(sys.stdin)['tag_name'].lstrip('v'))")
fi
echo "== 目标版本: v$VER"

# ---------- 2. 官方源码 ----------
SRCDIR=$WORK/frp-$VER
if [ ! -f "$SRCDIR/go.mod" ]; then
  echo "== 下载官方源码 v$VER"
  rm -rf "$SRCDIR"
  curl -sL "https://github.com/fatedier/frp/archive/refs/tags/v${VER}.tar.gz" -o "$WORK/src.tgz"
  mkdir -p "$SRCDIR" && tar xzf "$WORK/src.tgz" -C "$SRCDIR" --strip-components=1
fi

# ---------- 3. Go 工具链（按 go.mod 自动装）----------
GOVER=$(grep -aE '^go ' "$SRCDIR/go.mod" | head -1 | awk '{print $2}')
GOBIN=/opt/go/bin/go
NEED_INSTALL=1
if [ -x "$GOBIN" ]; then
  CUR=$("$GOBIN" version | grep -oE 'go[0-9.]+' | head -1 | sed 's/go//')
  NEED_INSTALL=0
  python3 -c "
import sys
def key(v): return [int(x) for x in v.split('.')]
sys.exit(0 if key('$CUR') >= key('$GOVER') else 1)" || NEED_INSTALL=1
fi
if [ "$NEED_INSTALL" = "1" ]; then
  echo "== 安装 Go $GOVER（源码要求）"
  curl -sL "https://go.dev/dl/go${GOVER}.linux-amd64.tar.gz" -o "$WORK/go.tgz"
  rm -rf /opt/go && tar -C /opt -xzf "$WORK/go.tgz"
fi
"$GOBIN" version

# ---------- 4. 源码编译（双架构，只编 frpc）----------
cd "$SRCDIR"
export CGO_ENABLED=0 GOPATH=/root/go GOMODCACHE=/root/go/pkg/mod GOCACHE=/root/.cache/go-build
mkdir -p "$GOPATH" "$GOCACHE"
for a in amd64 arm64; do
  echo "== go build linux/$a"
  GOOS=linux GOARCH=$a "$GOBIN" build -trimpath -tags noweb -ldflags "-s -w" -o "$WORK/frpc-$a" ./cmd/frpc
done
[ "$("$WORK/frpc-amd64" -v)" = "$VER" ] || { echo "版本号校验失败"; exit 1; }
echo "== 编译完成，frpc -v = $VER ✓"

# ---------- 5. 主包：套服务壳 + mkpkg + 签名 ----------
for pair in "amd64:x86_64" "arm64:aarch64_cortex-a53"; do
  BIN="$WORK/frpc-${pair%%:*}"; APKARCH="${pair##*:}"
  ROOT=$WORK/root-$APKARCH
  rm -rf "$ROOT"; mkdir -p "$ROOT/usr/bin" "$ROOT/etc/init.d" "$ROOT/etc/config"
  install -m755 "$BIN" "$ROOT/usr/bin/frpc"
  install -m755 "$SHELLDIR/frpc.init" "$ROOT/etc/init.d/frpc"
  install -m644 "$SHELLDIR/frpc.config" "$ROOT/etc/config/frpc"
  OUT=$DIST/frpc-${VER}_${APKARCH}.apk
  "$APKTOOL" mkpkg --no-xattrs --compat=3.0.0_pre2 -F "$ROOT" \
    -I name:frpc -I version:$VER -I arch:$APKARCH \
    -I "description:frp client (built from official source)" \
    -I license:Apache-2.0 -I maintainer:family \
    -I url:https://github.com/fatedier/frp \
    -o "$OUT"
  "$APKTOOL" --allow-untrusted adbsign --sign-key "$KEY" "$OUT"
  "$APKTOOL" --keys-dir "$(dirname "$KEY")" verify "$OUT" >/dev/null
  echo "== 完成: $OUT（验签 OK）"
done

# ---------- 6. UI 包（含「frp 客户端」定制，noarch）----------
# 版本号规则（主人定）：27.351.<编译日期 YYYYMMDD>.<当日流水码 NN>
SEQFILE="$DIST/.build-seq"
TODAY=$(date +%Y%m%d)
if [ -f "$SEQFILE" ] && [ "$(cut -d' ' -f1 "$SEQFILE")" = "$TODAY" ]; then
  N=$(( $(cut -d' ' -f2 "$SEQFILE") + 1 ))
else
  N=1
fi
printf '%s %s\n' "$TODAY" "$N" > "$SEQFILE"
UIVER="27.351.$TODAY.$(printf '%02d' "$N")"
UIOUT=$DIST/luci-app-frpc-$UIVER.apk
"$APKTOOL" mkpkg --no-xattrs --compat=3.0.0_pre2 -F "$UIROOT" \
  -s "post-install:$REPODIR/luci-app-frpc/post-install.sh" \
  -s "post-upgrade:$REPODIR/luci-app-frpc/post-install.sh" \
  -I name:luci-app-frpc -I version:$UIVER -I arch:noarch \
  -I "description:LuCI Support for frp client" \
  -I license:Apache-2.0 -I maintainer:OpenWrt LuCI community \
  -I url:https://github.com/openwrt/luci \
  -I depends:libc -I depends:luci-base -I depends:frpc \
  -I provides:luci-app-frpc-any \
  -o "$UIOUT"
"$APKTOOL" --allow-untrusted adbsign --sign-key "$KEY" "$UIOUT"
"$APKTOOL" --keys-dir "$(dirname "$KEY")" verify "$UIOUT" >/dev/null
echo "== 完成: $UIOUT（验签 OK）"

# ---------- 7. 发布 Release（tag=frpc-<版本>，发到插件库仓库）----------
TAG="frpc-$VER"
RID=$(curl -s "https://api.github.com/repos/$REPO/releases/tags/$TAG" -H "Authorization: Bearer $TOKEN" | python3 -c "import json,sys; print(json.load(sys.stdin).get('id',''))")
if [ -z "$RID" ]; then
  echo "== 新建 Release: $TAG"
  RID=$(python3 - "$TAG" "$VER" "$REPO" << 'PYEOF'
import json, sys, urllib.request
tag, ver, repo = sys.argv[1], sys.argv[2], sys.argv[3]
token = open('/root/ops/.github_token').read().strip()
body = json.dumps({'tag_name': tag, 'name': f'frpc {ver}（官方源码直编）',
  'body': f'frpc {ver}：从官方源码 v{ver} 编译（-tags noweb，裁剪自带 web 面板，管理统一走 LuCI），x86_64 + aarch64_cortex-a53，apk 已签名。\n配套 UI：luci-app-frpc 加强版（侧边栏「frp 客户端」定制）。\n新机器先装公钥再装包（一机一次）：wget -O /etc/apk/keys/xiaolongnv.pub.pem https://github.com/{repo}/releases/download/{tag}/xiaolongnv.pub.pem',
  'draft': False, 'prerelease': False}).encode()
req = urllib.request.Request(f'https://api.github.com/repos/{repo}/releases',
  data=body, headers={'Authorization': f'Bearer {token}', 'Content-Type': 'application/json'})
print(json.load(urllib.request.urlopen(req))['id'])
PYEOF
)
fi
for f in "$DIST/frpc-${VER}_x86_64.apk" "$DIST/frpc-${VER}_aarch64_cortex-a53.apk" "$UIOUT" "$REPODIR/keys/xiaolongnv.pub.pem"; do
  N=$(basename "$f")
  # 同名资产已存在则先删（重编同版本时覆盖）
  AID=$(curl -s "https://api.github.com/repos/$REPO/releases/$RID/assets" -H "Authorization: Bearer $TOKEN" | python3 -c "
import json,sys
for a in json.load(sys.stdin):
    if a['name'] == '$N':
        print(a['id']); break")
  [ -n "$AID" ] && curl -s -X DELETE "https://api.github.com/repos/$REPO/releases/assets/$AID" -H "Authorization: Bearer $TOKEN" -o /dev/null && echo "已删旧资产: $N"
  curl -s -X POST "https://uploads.github.com/repos/$REPO/releases/$RID/assets?name=$N" \
    -H "Authorization: Bearer $TOKEN" -H "Content-Type: application/octet-stream" --data-binary "@$f" \
    | python3 -c "import json,sys; print('上传', sys.argv[1], '->', json.load(sys.stdin).get('state'))" "$N"
done
echo "== 全部完成：Release https://github.com/$REPO/releases/tag/$TAG"
echo "== 本机产物: $DIST/"
