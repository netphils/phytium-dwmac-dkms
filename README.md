Phytium DWMAC Ethernet Driver (DKMS)

这是专为国产飞腾平台（飞腾 FTC663 / FT-2000/4 / D2000 / 长城等整机）适配现代 Linux（如 Arch Linux ARM，内核 6.x 和 7.x+）的千兆有线网卡驱动。

本仓库在原作者驱动的基础上，追加了一个**针对长城 GW-001M1A-FTF 整机（飞腾 FT-2000/4，ACPI HID `FTGM0001`）**的补丁，用于修复该机型在 Ubuntu 上板载有线网卡无法启用的问题，见「本仓库追加的补丁」一节。

主要修复的问题：
1. 架构识别：修复内核升级后将千兆 GMAC 误识别为百兆老网卡、随机生成 MAC 地址以及 MDIO 注册失败的问题。
2. 内核 ABI 兼容：自动适配新内核（Linux 6.19+ 及 7.x）中断结构体偏移变更，解决启动时申请中断失败（error -22）。
3. 千兆丢包根治：采用 RGMII_RXID 模式，消除 1000M 高频下 MAC 与 PHY 双重发送延时叠加冲突，实现千兆线速 0 丢包、0 延迟卡顿。
4. 电源时钟优化：修复休眠挂起时时钟双重释放报警。

一键安装：
git clone https://github.com/bin2yx/phytium-dwmac-dkms.git
cd phytium-dwmac-dkms
sudo ./install.sh

一键卸载：
sudo ./uninstall.sh

Arch Linux 用户也可以直接打包安装：
makepkg -si

注意：如果系统启用了引导镜像（initramfs），根文件系统里的新驱动不会自动进入引导镜像，开机时 initramfs 中的旧副本会先被加载，导致新驱动不生效。`dkms.conf` 的 `POST_INSTALL` 钩子与 `install.sh` 现在会自动重建镜像；如果手动执行过 `dkms install`，请补一次：

```bash
# Debian/Ubuntu
sudo update-initramfs -u -k all
# Arch
sudo mkinitcpio -P
```

排查技巧：用 `cat /sys/module/dwmac_phytium/srcversion` 查看运行中模块的 `srcversion`，与 `modinfo -F srcversion /lib/modules/$(uname -r)/updates/dkms/dwmac-phytium.ko.zst` 比对；不一致说明加载的是 initramfs 里的旧副本。

## 本仓库追加的补丁：长城 GW-001M1A-FTF（飞腾 FT-2000/4）DMA 修复

适用机型：**长城 GW-001M1A-FTF**（飞腾 **FT-2000/4**，板载千兆 GMAC 的 ACPI HID 为 **`FTGM0001`**，PHY 为 Qualcomm Atheros AR8035）。

问题现象：驱动能绑定、能识别 PHY 和 MAC，但 `ip link set <iface> up` 报 `RTNETLINK answers: Cannot allocate memory`，内核日志报：

```
dwmac-phytium FTGM0001:00 enaftgm1i0: stmmac_setup_dma_desc: DMA descriptors allocation failed
```

根因：`FTGM0001` 在 ACPI DSDT 中既没有 `_DMA` 属性也没有 `_CCA`（本机型实测 DSDT 中 `_CCA` 出现 0 次），也不在 IORT 描述范围内。因此 arm64 上 `acpi_dma_supported()` 返回 false（内核开了 `CONFIG_ACPI_CCA_REQUIRED=y`），ACPI 核心按 `DEV_DMA_NOT_SUPPORTED` 给设备安装了 `dma_dummy_ops`。该 ops 的 `dma_supported()` 恒返回 0、且没有 `->alloc()`，于是：

- `dma_set_mask()` 返回 `-EIO`
- `dma_alloc_coherent()` 静默返回 `NULL`

最终 `stmmac` 的 DMA 描述符分配失败，接口无法打开（`-ENOMEM`）。

补丁内容：在 `dwmac_phytium_probe()` 中丢弃这套 dummy ops，回落到通用的 dma-direct 实现，并设置 32 位一致性掩码：

```c
#include <linux/dma-map-ops.h>
...
	/* FTGM0001 has no _DMA property and no IORT entry, ... */
	set_dma_ops(&pdev->dev, NULL);
	if (!pdev->dev.dma_mask)
		pdev->dev.dma_mask = &pdev->dev.coherent_dma_mask;
	dma_set_mask_and_coherent(&pdev->dev, DMA_BIT_MASK(32));
```

验证环境：Ubuntu 26.04 / 内核 `7.0.0-30-generic`（aarch64），长城 GW-001M1A-FTF（FT-2000/4）。打补丁后接口正常 up，`Link is Up - 1Gbps/Full`，可正常收发报文，`rx_errors` / `tx_errors` / `rx_crc_errors` 全为 0。

> 更「正统」的修法是让固件在 DSDT 中为 `FTGM0001` 补上 `_CCA (1)`，内核便会走 `DEV_DMA_COHERENT` 正常路径；但改固件不现实，故在驱动侧兜底。
>
> 注：飞腾官方内核里的 `dwmac-phytium` 驱动匹配的 ACPI HID 是 `PHYT0004`，与本机型 DSDT 中的 `FTGM0001` 不同，官方原版在这类整机上不会绑定。

## 本仓库追加的补丁：开机首次 `open` 复位超时重试

问题现象：开机后模块已自动加载、PHY 和 MAC 也能识别，但首次 `ip link set <iface> up`（通常是 NetworkManager 自动激活时）偶发失败，接口停在 `DOWN` / `unavailable`，内核日志报：

```
dwmac-phytium FTGM0001:00 enaftgm1i0: Failed to reset the dma
dwmac-phytium FTGM0001:00 enaftgm1i0: stmmac_hw_setup: DMA engine initialization failed
dwmac-phytium FTGM0001:00 enaftgm1i0: __stmmac_open: Hw setup failed
```

根因：该板卡的 GMAC 时钟/复位由固件（ACPI/DSDT）管理，驱动里的 `stmmac_clk` 只是为了满足 stmmac 框架而注册的软件固定频率时钟（`clk_csr = -1`、`pclk = NULL`）。开机早期首次 `open` 与固件侧上电/复位时序存在竞态，GMAC 的 DMA 软复位偶发超时；再次 `open`（即重新执行一遍复位）通常就能成功。因此模块本身没有问题，重载模块或手动 `ip link up` 都能恢复。

补丁内容：`stmmac_open()` 未导出，驱动在 `stmmac_dvr_probe()` 成功后复制一份 `net_device_ops`，包一层 `ndo_open`：首次 `open` 失败时按指数退避重试，默认 5 次、初始间隔 200 ms（上限 2 s），并在日志中打印每次重试：

```
open failed (-16), retry 1/5 in 200 ms
```

重试次数与间隔可通过模块参数调整：

```bash
sudo modprobe dwmac_phytium open_retries=10 open_retry_delay_ms=100
# 或写入 /etc/modprobe.d/phytium-dwmac.conf:
options dwmac_phytium open_retries=10 open_retry_delay_ms=100
```

将 `open_retries` 设为 `0` 可关闭该重试行为。该补丁不改变硬件复位流程本身，只是让首次复位超时后自动重试整个 `open`（内含 MAC/DMA 复位），避免接口一直停在 `unavailable`。
