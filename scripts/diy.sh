#!/bin/bash
# ============================================================
# A1800 固件定制脚本
# 由 .github/workflows/build.yml 在 make defconfig 之前调用
# 工作目录：openwrt/
# ============================================================
set -e

echo "=== 1. 添加软件包 ==="

add_pkg() {
    local p="$1"
    if grep -q "^CONFIG_PACKAGE_${p}=" .config 2>/dev/null; then
        sed -i "s|^CONFIG_PACKAGE_${p}=.*|CONFIG_PACKAGE_${p}=y|" .config
    else
        echo "CONFIG_PACKAGE_${p}=y" >> .config
    fi
    echo "  + ${p}"
}

# --- 主题 ---
add_pkg luci-theme-argon
add_pkg luci-app-argon-config

# --- 简体中文 ---
add_pkg luci-i18n-base-zh-cn
add_pkg luci-i18n-firewall-zh-cn

# --- 命令行工具（SSH 进去用得上的）---
add_pkg nano
add_pkg htop
add_pkg curl
add_pkg tcpdump
add_pkg iperf3
add_pkg ethtool
add_pkg mtr
add_pkg screen
add_pkg bash

# --- 可选：想加代理就把下面三行取消注释 ---
# add_pkg mihomo
# add_pkg luci-app-mihomo
# add_pkg kmod-tun

echo
echo "=== 2. 写入固件内置的默认配置（files/ 会被打包进镜像）==="

mkdir -p files/etc/uci-defaults

cat > files/etc/uci-defaults/99-a1800-defaults <<'EOF'
#!/bin/sh
# 首次启动执行一次，之后不再运行

# 主机名
uci set system.@system[0].hostname='A1800'

# 时区 中国标准时间
uci set system.@system[0].timezone='CST-8'
uci set system.@system[0].zonename='Asia/Shanghai'

# 默认主题 Argon
uci set luci.main.mediaurlbase='/luci-static/argon'

uci commit system
uci commit luci

exit 0
EOF
chmod +x files/etc/uci-defaults/99-a1800-defaults
echo "  files/etc/uci-defaults/99-a1800-defaults 已写入"

echo
echo "=== 2b. 预置 SSH 公钥（刷完直接密钥登录，不需要密码/显示器/LAN 口）==="

mkdir -p files/etc/dropbear
cat > files/etc/dropbear/authorized_keys <<'KEYEOF'
ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIIjxRbqFdxdxSi1xcGYwOCKG5zUQ4bPrErs2SEJCOHzC a1800-admin
KEYEOF
chmod 600 files/etc/dropbear/authorized_keys
echo "  files/etc/dropbear/authorized_keys 已写入（1 把公钥）"

# 确保 dropbear 允许密钥认证 + WAN 侧放行管理网段
# 这两件事不做，刷完从 MJQ 侧就进不去（WAN 默认 REJECT）
cat > files/etc/uci-defaults/99-ssh <<'EOF'
#!/bin/sh

# 只允许密钥认证
uci set dropbear.@dropbear[0].PasswordAuth='off'
uci set dropbear.@dropbear[0].RootPasswordAuth='off'
uci set dropbear.@dropbear[0].Port='22222'

# 不要设置 Interface —— 让它监听所有地址。
# 设成 'lan wan' 会因为 DHCP 接口启动时序取不到地址导致整个服务不启动。
uci delete dropbear.@dropbear[0].Interface 2>/dev/null

# WAN 侧放行管理网段访问 SSH（只允许 192.168.0.0/24）
while uci -q delete firewall.sshwan; do :; done
uci set firewall.sshwan=rule
uci set firewall.sshwan.name='Allow-SSH-From-MJQ'
uci set firewall.sshwan.src='wan'
uci set firewall.sshwan.src_ip='192.168.0.0/24'
uci set firewall.sshwan.proto='tcp'
uci set firewall.sshwan.dest_port='22222'
uci set firewall.sshwan.target='ACCEPT'
uci set firewall.sshwan.family='ipv4'

uci commit dropbear
uci commit firewall
/etc/init.d/dropbear restart
/etc/init.d/firewall reload
exit 0
EOF
chmod +x files/etc/uci-defaults/99-ssh
echo "  files/etc/uci-defaults/99-ssh 已写入（仅密钥 + WAN 放行 192.168.0.0/24:22222）"

echo
echo "=== 2c. 预置网络配置（兜底：即使用 -n 刷机也有正确的 WAN/LAN）==="

mkdir -p files/etc/config
cat > files/etc/config/network <<'NETEOF'
config interface 'loopback'
	option device 'lo'
	option proto 'static'
	option ipaddr '127.0.0.1'
	option netmask '255.0.0.0'

config globals 'globals'
	option ula_prefix 'auto'

config device
	option name 'br-lan'
	option type 'bridge'
	list ports 'lan1'
	list ports 'lan2'
	list ports 'lan3'

config interface 'lan'
	option device 'br-lan'
	option proto 'static'
	option ipaddr '192.168.2.1'
	option netmask '255.255.255.0'

config interface 'wan'
	option device 'wan'
	option proto 'dhcp'

config interface 'wan6'
	option device '@wan'
	option proto 'none'
NETEOF
echo "  files/etc/config/network 已写入（LAN 192.168.2.1 / WAN DHCP / IPv6 关闭）"

echo
echo "=== 3. 当前自定义包清单 ==="
grep -c "^CONFIG_PACKAGE_.*=y" .config | xargs -I{} echo "  .config 中启用的软件包总数: {}"

echo "=== diy.sh 完成 ==="
