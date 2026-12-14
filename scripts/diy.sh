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
echo "=== 3. 当前自定义包清单 ==="
grep -c "^CONFIG_PACKAGE_.*=y" .config | xargs -I{} echo "  .config 中启用的软件包总数: {}"

echo "=== diy.sh 完成 ==="
