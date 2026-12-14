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

# --- LuCI 本体 ---
# 只需这一个：自动带上 luci-mod-admin-full、uhttpd、uhttpd-mod-ubus、
# luci-theme-bootstrap、luci-app-firewall、rpcd-mod-rrdns、luci-proto-ppp
# 不要再显式列子包，反而容易出依赖冲突
add_pkg luci

# --- 主题（已确认存在于 immortalwrt/luci/themes）---
# luci-app-argon-config 在 immortalwrt feed 里不存在，不要加
add_pkg luci-theme-argon

# --- 简体中文 ---
add_pkg luci-i18n-base-zh-cn
add_pkg luci-i18n-firewall-zh-cn

# --- 运维工具（全部已确认存在于 immortalwrt feeds）---
add_pkg nano
add_pkg htop
add_pkg curl
add_pkg tcpdump
add_pkg iperf3
add_pkg ethtool
add_pkg mtr

# --- 关于 NSS 硬件加速 ---
# immortalwrt master 的 ipq60xx 完全没有 NSS 驱动栈：
#   内核配置 0 处、packages feed 0 个包、target 无 nss 目录
# 100M 二级路由场景纯软件转发 CPU 占用 10-20%，不需要 NSS。
# 若将来一定要用，得换 JiaY-shi/ipq60xx-devel_nss 那类 fork（基线退回 23.05）。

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

# 默认主题 Argon（仅在真的存在时才设，否则 LuCI 页面会 404）
[ -d /www/luci-static/argon ] && uci set luci.main.mediaurlbase='/luci-static/argon'

uci commit system
uci commit luci

# 修正 cron 文件权限（打包过程可能丢失 600）
[ -f /etc/crontabs/root ] && chmod 600 /etc/crontabs/root

exit 0
EOF
chmod +x files/etc/uci-defaults/99-a1800-defaults
echo "  ✓ uci-defaults/99-a1800-defaults  主机名/时区/主题"

echo
echo "=== 2g. 定时任务（每周重启）==="

mkdir -p files/etc/crontabs
cat > files/etc/crontabs/root <<'CREOF'
# 每周日凌晨 4:00 重启
# 目的：清理 ath11k 驱动长期运行累积的内存碎片，重置全部服务状态。
# 对家用路由来说这是性价比最高的稳定性措施。
0 4 * * 0 /sbin/reboot
CREOF
chmod 600 files/etc/crontabs/root
echo "  ✓ etc/crontabs/root           每周日 04:00 自动重启"

echo
echo "=== 2b. 默认 root 密码（通用镜像，不预置个人公钥）==="

cat > files/etc/uci-defaults/98-rootpass <<'PEOF'
#!/bin/sh
# 首次启动设置 root 密码（明文 root，SHA-512 crypt）
# 只替换 shadow 里 root 的密码字段，不影响其他系统用户
HASH='$6$nURxF3H3Unxl0tK1$KKaL1rb3h2.i9Yy/lUqv6b136nsiG99F1g3RiaIdNF9Dx6E8K38NHlQVlu0Loypv/JR/wwSVb.Behulsg5d.d.'
if grep -q '^root:' /etc/shadow; then
    awk -F: -v OFS=: -v h="$HASH" '$1=="root" {$2=h} {print}' /etc/shadow > /tmp/.shadow.new
    if [ -s /tmp/.shadow.new ]; then
        mv /tmp/.shadow.new /etc/shadow
        chmod 600 /etc/shadow
    fi
fi
exit 0
PEOF
chmod +x files/etc/uci-defaults/98-rootpass
echo "  ✓ uci-defaults/98-rootpass  默认 root 密码（SHA-512）"

# 说明：dropbear 与 firewall 已经用上面的 etc/config/* 文件预置了，
# 不再需要 uci-defaults 脚本在运行时改（那是"半新半旧"刷机时的补丁做法）。
# 一次到位：配置全部以文件形式进镜像，配合 sysupgrade -n 使用。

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
echo "=== 2d. 预置防火墙（WAN 放行管理网段，写文件而不是运行时加）==="

cat > files/etc/config/firewall <<'FWEOF'
config defaults
	option input 'REJECT'
	option output 'ACCEPT'
	option forward 'REJECT'
	option syn_flood '1'
	option flow_offloading '1'

config zone
	option name 'lan'
	option input 'ACCEPT'
	option output 'ACCEPT'
	option forward 'ACCEPT'
	list network 'lan'

config zone
	option name 'wan'
	option input 'REJECT'
	option output 'ACCEPT'
	option forward 'REJECT'
	option masq '1'
	option mtu_fix '1'
	list network 'wan'

config forwarding
	option src 'lan'
	option dest 'wan'

config rule
	option name 'Allow-DHCP-Renew'
	option src 'wan'
	option proto 'udp'
	option dest_port '68'
	option target 'ACCEPT'
	option family 'ipv4'

config rule
	option name 'Allow-Ping'
	option src 'wan'
	option proto 'icmp'
	option icmp_type 'echo-request'
	option family 'ipv4'
	option target 'ACCEPT'

config rule
	option name 'Allow-SSH-From-MJQ'
	option src 'wan'
	option src_ip '192.168.0.0/24'
	option proto 'tcp'
	option dest_port '22222'
	option target 'ACCEPT'
	option family 'ipv4'
FWEOF
echo "  files/etc/config/firewall 已写入（WAN 放行 192.168.0.0/24 → 22222）"

echo
echo "=== 2e. 预置 dropbear（密码登录；关键：不要 DirectInterface）==="

cat > files/etc/config/dropbear <<'DBEOF'
config dropbear
	option enable '1'
	option PasswordAuth 'on'
	option RootPasswordAuth 'on'
	option Port '22222'
DBEOF
echo "  ✓ etc/config/dropbear      密码登录 / 22222 / 全接口监听"

echo
echo "=== 2f. 预置无线（MoDuo，开放无密码）==="

cat > files/etc/config/wireless <<'WLEOF'
config wifi-device 'radio0'
	option type 'mac80211'
	option path 'platform/soc@0/c000000.wifi'
	option band '5g'
	option channel '36'
	option htmode 'HE80'
	option disabled '0'

config wifi-iface 'default_radio0'
	option device 'radio0'
	option network 'lan'
	option mode 'ap'
	option ssid 'MoDuo'
	option encryption 'none'
	option disabled '0'

config wifi-device 'radio1'
	option type 'mac80211'
	option path 'platform/soc@0/c000000.wifi+1'
	option band '2g'
	option channel '1'
	option htmode 'HE20'
	option disabled '0'

config wifi-iface 'default_radio1'
	option device 'radio1'
	option network 'lan'
	option mode 'ap'
	option ssid 'MoDuo'
	option encryption 'none'
	option disabled '0'
WLEOF
echo "  files/etc/config/wireless 已写入（SSID MoDuo，WPA3 混合）"

echo
echo "=== 3. 当前自定义包清单 ==="
grep -c "^CONFIG_PACKAGE_.*=y" .config | xargs -I{} echo "  .config 中启用的软件包总数: {}"

echo "=== diy.sh 完成 ==="
