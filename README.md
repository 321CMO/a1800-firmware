# A1800 自制固件

JDCloud AX1800 Pro（`jdcloud,re-ss-01` / IPQ6000 / aarch64）的 OpenWrt 固件构建仓库。

基于 **immortalwrt master** —— 这是目前唯一支持该设备的源码分支（官方 `openwrt-24.10` 尚未 backport）。

## 目录

```
.github/workflows/build.yml   云编译流程
configs/ipq60xx.config        基线配置（只锁目标平台与设备）
scripts/diy.sh                软件包与默认配置在这里改
```

## 版本策略（为什么固定 commit）

当前锁定：**`3fa0682adf`**（2026-12-10，Merge Official Source）

选它的三个理由：

1. **这只板子只有 master 支持** —— `openwrt-24.10` / `openwrt-25.12` / `v25.12.x` 全部没有 `jdcloud_re-ss-01`，只能跟 master。
2. **2026-12-06 上游合入 15 条 IPQ6018 CPR4 修复** —— 涉及 CPU 电压曲线、频率拐点、环形振荡器选择。这些直接决定 CPU 跑不跑得稳、会不会异常发热。**12-06 之前的版本没有**，不能用。
3. **12-10 是这批修复之后唯一一次完整 upstream merge** —— 到 12-14 为止 `qualcommax` 目录再没有改动，是干净的静默点。

固定 commit 的收益：**每次构建产物可复现**，不会出现"上周能编、这周编不过"（master 漂移最常见的坑）。

**升级方式**：改 `.github/workflows/build.yml` 里的 `PINNED_COMMIT`，同时在这里补一条升级理由。

## 用法

### 1. 建仓库并推送

```bash
cd ~/WorkBuddy/服务器运维/a1800-firmware
git init
git add .
git commit -m "init: A1800 固件构建"
git branch -M main
git remote add origin git@github.com:<你的用户名>/a1800-firmware.git
git push -u origin main
```

### 2. 触发编译

推到 GitHub 后自动触发；也可以到仓库页面 **Actions → Build A1800 Firmware → Run workflow** 手动跑。

首次约 3–4 小时（要拉 toolchain 和全部源码），之后有缓存约 1 小时。

### 3. 下载产物

Actions 跑完后，在该次运行页面底部 **Artifacts** 下载 `a1800-firmware-<commit>.zip`。

里面关键的两个文件：

| 文件 | 用途 |
|---|---|
| `...-squashfs-sysupgrade.bin` | 系统内升级（保留配置） |
| `...-squashfs-factory.bin` 或 `.itb` | U-Boot Web 界面刷（全新安装） |

## 默认登录

| 入口 | 用户名 | 密码 | 端口 | 访问范围 |
|---|---|---|---|---|
| **SSH** | `root` | `root` | `22222` | 所有接口 |
| **LuCI** | `root` | `root` | `80` | 仅 LAN（192.168.2.1） |

**这是通用镜像的临时凭据，刷完请立即改**：

```bash
passwd          # 改 root 密码，LuCI 同步生效
```

密码以 **SHA-512 crypt 哈希**形式写在 `files/etc/uci-defaults/98-rootpass`，仓库里**不含明文**。

要换默认密码：

```bash
# 生成新哈希
python3 -c "from passlib.hash import sha512_crypt; print(sha512_crypt.using(rounds=5000, salt_size=16).hash('新密码'))"
# 或
openssl passwd -6 '新密码'

# 替换 scripts/diy.sh 里 HASH= 那一行
```

## 改固件内容

**只改 `scripts/diy.sh`**：

- 加/删软件包 → 改 `add_pkg` 那几行
- 改默认主机名、时区、主题 → 改 `files/etc/uci-defaults/99-a1800-defaults`
- 想预置配置（WiFi、网络）→ 在同一个 uci-defaults 脚本里加 `uci set`

改完 push，Actions 自动重跑。

## 刷机

### 方式 A：系统内升级（推荐，保留配置）

```bash
scp -P 22222 xxx-squashfs-sysupgrade.bin root@192.168.0.103:/tmp/
ssh -p 22222 root@192.168.0.103
sysupgrade -v /tmp/xxx-squashfs-sysupgrade.bin
```

想彻底干净（不保留配置）加 `-n`：

```bash
sysupgrade -n -v /tmp/xxx-squashfs-sysupgrade.bin
```

### 方式 B：U-Boot Web 界面（固件起不来时用）

1. 拔电源和所有网线
2. 按住 reset 不放，插电
3. 等指示灯变色后松开
4. 电脑网线接 LAN 口，静态 IP 设 `192.168.1.10`
5. 浏览器开 `http://192.168.1.1`
6. 选 **Firmware update** → 上传 factory 镜像 → 等重启

## 救砖

这台设备跑的是 **u-boot_mod（pepe2k）**，带完整 Web 恢复界面，几乎不可能刷死：

| 分区 | 内容 | 说明 |
|---|---|---|
| p1 | SBL1 | **绝对不要动**，刷坏要上编程器 |
| p13 / p14 | U-Boot | A/B 双副本，MD5 一致，互为备份 |
| p15 | ART | 每台唯一的 MAC/SN/WiFi 校准，**丢了永不可恢复** |

**备份位置**：`~/a1800-backup/partitions-20261214/`（p1–p17 + GPT + U-Boot env + SHA256）

Web 界面里除了刷固件，还能刷 ART / CDT / GPT / U-Boot 本身 —— 只要 U-Boot 还在，就永远能救回来。

## 已知坑

1. **官方 `ipq60xx.mk` 可能缺 sysupgrade 定义** —— 表现是刷完配置存不住、重启回初始状态。若遇到，需要在源码里补：

   ```
   IMAGE/sysupgrade.bin/squashfs := append-rootfs | pad-to 64k | sysupgrade-tar rootfs=$$$$@ | append-metadata
   ```

2. **刷机时只接 LAN，不接 WAN** —— 避免设备联网或自动升级。

3. **dropbear 的 `Interface` 不要写多个值** —— `lan wan` 会导致整个服务不启动（dhcp 接口取不到地址时连带失败）。正确做法是留空监听所有地址，用防火墙控制访问边界。

## 硬件参数（备查）

```
SoC        Qualcomm IPQ6000 (ipq60xx, 4×A53)
内存       1GB DDR4
存储       eMMC 230GB（p18=2G rootfs, p24=228G 未挂载）
无线       IPQ6018 双频 WiFi 6（5G 1201Mbps + 2.4G 574Mbps）
有线       1×WAN + 3×LAN 千兆
原厂 U-Boot  已刷 u-boot_mod 2024.05.10，Web 恢复 @ 192.168.1.1
```
