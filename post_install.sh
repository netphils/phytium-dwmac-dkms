#!/usr/bin/env bash
# 重建引导镜像，让开机加载的 initramfs 里也带上新编译的驱动。
# 模块装在 updates/dkms/ 下，若 initramfs 里仍是旧副本，开机会先加载旧驱动。
set -u

for kver in "${kernelver:-$(uname -r)}"; do
    if command -v update-initramfs >/dev/null 2>&1; then
        update-initramfs -u -k "$kver"
    elif command -v mkinitcpio >/dev/null 2>&1; then
        mkinitcpio -P
    else
        echo "post_install: 未找到 initramfs 工具，请手动重建引导镜像" >&2
    fi
done
