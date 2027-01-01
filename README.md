# openwrt-plugin — 自编译 OpenWrt 插件库

自己维护的 OpenWrt 插件编译库：源码、定制、编译流水线、签名公钥全在这一个仓库里，编译在 GitHub Actions 云端跑，产物发到本仓库 Release。

## 目录结构

```
.github/workflows/build-frpc.yml   # frpc 编译流水线（核心，云端一键编译）
packages/frpc/shell/               # frpc 服务壳（frpc.init UCI→TOML + 默认配置）
ui/luci-app-frpc/                  # UI 文件根（dllkids 加强版 + 「frp 客户端」侧边栏定制）
keys/xiaolongnv.pub.pem            # apk 签名公钥（装到目标机 /etc/apk/keys/）
docs/                              # 使用说明
```

## frpc 怎么编译（不用记命令）

1. 打开本仓库 Actions 页 → 左侧选 **build-frpc** → Run workflow；
2. 版本号**留空** = 自动拉 frp 官方最新版源码编译（也可填指定版本，不带 v）；
3. 编完自动发 Release，tag = `frpc-<版本>`，含三件套：
   - `frpc-<版本>_x86_64.apk`（x86 机器，如 114）
   - `frpc-<版本>_aarch64_cortex-a53.apk`（小米 AX3000T，升级 apk 系统后用）
   - `luci-app-frpc-<版本>.apk`（UI 包，noarch 通用，自动带「frp 客户端」定制）

## 装包规矩（防 UNTRUSTED）

1. 新机器先装公钥：`keys/xiaolongnv.pub.pem` → `/etc/apk/keys/`，之后 `apk add` 直接装；
2. AX3000T 是 opkg 系统用 ipk；114/iStoreOS 25.12 是 apk 系统用 apk；
3. 编译规矩（主人定的）：**只编主包 frpc + UI 包**，其他（frps/ipk/i18n）一律不编。

## 以后加新插件

每种插件一个目录 `packages/<插件名>/`（源码壳/配置）+ 需要定制的 UI 放 `ui/<插件名>/`，
再照 `build-frpc.yml` 复制一条新工作流即可。

## 本机应急通道（113）

云端不通时，113 本机有同款脚本可手动编译：
`/root/ops/frpc-src-build.sh`（源码直编）/ `/root/ops/frpc-build-all.sh`（成品套壳备选）/
`/root/ops/frpc-ui-build.sh`（UI 单独打）。SOP：`/root/ops/frpc-apk自编译与签名-SOP-20261228.md`。
