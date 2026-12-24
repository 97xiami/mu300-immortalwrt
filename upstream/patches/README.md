# MU300 mainline 补丁系列

`build.sh` 先运行 `port/install.py`，然后按名称顺序应用以下补丁：
`patches/*.patch`，对于 6.18 内核还会应用 `patches/6.18/*.patch`。补丁必须能应用或
已经应用；其他任何情况都会终止构建。

## Linux 6.18.71 的变更

* 两个本地 `0025` USB 补丁已被 stable backports 取代，并合并为一个：
  * `usb: gadget: f_ncm: restart the TX timer if the TX freelist is empty` 已包含在 6.18.66
    中（stable `d6676f2bdd57`，mainline `78585f90feb3`），因此移除了
    `0025-usb-ncm-retry-busy-timer-flush.patch`。6.18.71 的 `ncm_tx_timeout()` 会检查
    `ret == NETDEV_TX_BUSY`，并以相同的 300 us 截止时间重启定时器。
  * `usb: gadget: f_ncm: prevent double-free of OS descriptor table` 已包含在 6.18.69
    中（stable `5aa9573e69e4`，mainline `0f02f0a79b33`）；6.18.71 的 `ncm_unbind()`
    已经会清空 `f->os_desc_table`。因此移除了旧的
    `0025-usb-gadget-ncm-rndis-os-desc-table-double-free.patch` 中的 `f_ncm` 部分。
  * 该补丁的另一半 `f_rndis`（`rndis_unbind()` 清空 `f->os_desc_table`）在 6.18.71 中
    **尚未**进入 upstream，因此保留在
    `0025-usb-gadget-rndis-os-desc-table-double-free.patch` 中。
* `0019-power-UMP9620-battery-board-isolation.patch`：为 6.18.71 刷新了 include hunk。
  `bq256xx_charger.c` 在 6.18.54 之后新增了 `#include <linux/gpio/consumer.h>`，因此该 hunk 以前
  会以 fuzz 2 应用；修改内容及其位置未变。
* `patches/7.2/` 已随 7.x 支持一起移除；本内核树只构建 6.18。
