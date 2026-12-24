# MU300 mainline patch series

`build.sh` runs `port/install.py` first, then applies these in name order:
`patches/*.patch` and, for a 6.18 kernel, `patches/6.18/*.patch`. A patch must either apply or
already be applied; anything else stops the build.

## Changes for Linux 6.18.71

* The two local `0025` USB patches were superseded by stable backports and are replaced by one:
  * `usb: gadget: f_ncm: restart the TX timer if the TX freelist is empty` is in 6.18.66
    (stable `d6676f2bdd57`, mainline `78585f90feb3`), so
    `0025-usb-ncm-retry-busy-timer-flush.patch` was removed. 6.18.71's `ncm_tx_timeout()` checks
    `ret == NETDEV_TX_BUSY` and restarts the timer with the same 300 us deadline.
  * `usb: gadget: f_ncm: prevent double-free of OS descriptor table` is in 6.18.69
    (stable `5aa9573e69e4`, mainline `0f02f0a79b33`); 6.18.71's `ncm_unbind()` already clears
    `f->os_desc_table`. The `f_ncm` hunk of the old
    `0025-usb-gadget-ncm-rndis-os-desc-table-double-free.patch` was therefore dropped.
  * The `f_rndis` half of that patch (`rndis_unbind()` clearing `f->os_desc_table`) is **not**
    upstream in 6.18.71, so it is kept in
    `0025-usb-gadget-rndis-os-desc-table-double-free.patch`.
* `0019-power-UMP9620-battery-board-isolation.patch`: the include hunk was refreshed for 6.18.71.
  `bq256xx_charger.c` gained `#include <linux/gpio/consumer.h>` after 6.18.54, so the hunk used to
  apply with fuzz 2; the edit and its position are unchanged.
* `patches/7.2/` was removed together with 7.x support; this tree builds 6.18 only.
