# ImmortalWrt Installer (ZTE F50 / MU300 · ImmortalWrt)

## 中文

### 开始之前

安装器是一个普通固件目录：完整解压后保留全部子目录。Windows 双击根目录的 **ImmortalWrt-Installer.exe**；Linux 运行根目录的 **ImmortalWrt-Installer**（例如 `./ImmortalWrt-Installer`）。Windows 无需另装 Python、Node 或 Rust；Linux 需要系统已安装 GTK/WebKitGTK 运行库（Tauri 2 桌面程序依赖）。不要只复制单个可执行文件。

安装前备份重要文件，确认固件目录适用于你的机型，并保持设备稳定供电。在 Android 中开启 USB 调试、允许这台电脑调试，并准备好 Magisk/root。安装器只接受 `DISTRIB_ID='ImmortalWrt'` 的系统；目标设备上的系统目录为 `immortalwrt`。

MU300 系列在 Windows 通过有线 ADB 检查设备时，安装器会自动禁用该设备的 MTP 文件传输接口并显示通知，以避开原厂 USB 冲突。ADB、USB 网卡和串口保持启用，MTP 不会自动恢复。禁用失败只提示，不中断安装；无线 ADB 跳过处理。

只有无线 ADB 时，先将电脑连接到设备所在网络，展开设备选择区的“无线 ADB 连接”，填写 `192.168.0.1` 并点击“连接”。地址或端口不同请填写实际值，例如 `192.168.0.1:5555`。设备需已开启无线 ADB；Android 要求配对时，先按设备提示完成配对。Linux 也可在安装包目录运行 `./tools/linux/adb connect 192.168.0.1`，Windows 可运行 `.\tools\adb.exe connect 192.168.0.1`。

在设备选择区点击“检查设备”；确认安装包已校验通过后再检查。Linux 命令行入口 `launchers/*.sh` 会优先使用随包的 `tools/linux/backend/immortalwrt-backend`；没有桌面环境时，也可使用兼容命令行入口（需要 Python 与 `requirements-build.txt` 依赖）。

### 选择用途

- **安装 ImmortalWrt**：首次安装到独立内置分区，或重装已有内置分区。安装器优先使用 GPT 未分配空间；不足时才需要缩容 Android userdata。
- **更新 ImmortalWrt**：通过 SSH 对本机已安装系统做保留配置更新，保留已有容量与设备固件。
- **继续未完成的安装**：选择原安装记录，接着完成中断的安装或 Android 重置后的续装。
- **临时启动已安装的 ImmortalWrt**：从 Android 启动已有系统，不改变默认启动选择。正常只修改 misc；检测到启动镜像损坏或与系统盘布局不匹配时，会在原确认页展示启动修复计划。也可勾选“重建启动镜像”处理未被自动识别的启动失败。先备份另一槽 boot 和 misc，再用与现有模块版本匹配的固件目录重建、写入并回读校验 boot，最后临时启动；不重装系统、不重新分区。
- **高级选项**：重装已有内置分区、卸载内置系统、回收空闲空间，或使用实验性 userdata 镜像。**userdata 镜像是实验性功能，可能损坏 Android F2FS 文件系统**，建议优先选择独立内置分区。

### 独立内置分区

选择需要分给 ImmortalWrt 的容量。安装器优先使用已有未分配空间；不足时才需要缩小 Android 用户数据分区。最终计划会列出 Android 保留空间、ImmortalWrt 分配空间，以及是否会清空数据。

图形安装器默认优先在线保数据缩容，支持 eMMC 和 UFS。F2FS 的搬移与缩小由正在运行的 Android 内核完成，FBE／metadata 加密的数据通过 Android 已解密映射处理，无需在 initramfs 解密。成功后正常重启 Android、校验主备超级块、UUID、映射容量及 GPT，再继续安装。不会清空 Android，也不需要重新设置 Magisk。

**“使用全部已分配的 ImmortalWrt 分区容量”建议保持开启**：例如分配 10 GiB，安装完成后便使用这 10 GiB，不会额外占用 Android 的剩余空间。

安装完成后点击“重启设备”或手动重启进入 ImmortalWrt。首次启动会做离线分区准备，可能需要数分钟。管理地址默认为 `http://192.168.77.1`。

### 加密 userdata：重置后自动续装

只有选择了清空数据的离线缩容方案时，**Android 应用、账号、照片和内部存储会全部清空**；在线保数据方案不执行重置。请先自行备份个人数据，并仔细核对安装计划中的重置提示。

1. 保持设备供电，按提示进入原厂 Recovery 完成格式化并重启。
2. 进入 Android 后，完成初始设置。
3. 开启开发者选项和 USB 调试，允许这台电脑调试并授予 root。
4. 打开安装器的“继续未完成的安装”，选择原记录继续。root 直接可用时会自动继续；否则恢复 Magisk 并允许 root 请求。

安装完成后进入 ImmortalWrt，检查管理页面并按需重新配置无线。安装记录与备份继续保留在本机。

### 更新与自动重启

更新只适用于相同内核与相同 ImmortalWrt 系统版本的固件目录；不支持跨内核或跨系统版本升级。填写设备管理地址和 SSH root 密码，检查设备后确认更新计划。更新通过 SSH 使用本机更新脚本，保留设置、分区容量和设备固件；写入会经过校验，完成后设备自动重启。安装器通过新的启动标识、硬件身份和实际文件系统容量确认更新完成。

### 卸载内置 ImmortalWrt 并归还空间

先在 ImmortalWrt 管理页面导出需要保留的配置，再通过设备的系统切换功能回到 Android，开启调试并授予 root。在安装器的“高级选项”中选择“卸载并归还空间”，检查设备并查看卸载计划。

**没有原安装记录也可以检查卸载。** 安装器会核验当前分区表、启动镜像和设备上的安装标记。核验通过后，仅将紧邻 userdata 的 ImmortalWrt 分区容量归还 Android，不合并其他空闲空间；不相邻的 ImmortalWrt 分区只释放为空闲，不扩大 Android。请以计划中的“Android 容量”“归还 Android 的空间”和“释放为空闲的空间”为准。无法核实安装归属或分区边界时会停止，不能只凭分区名称删除。执行前会为本次卸载新建记录和备份，请保留。

FBE＋metadata 加密的 F2FS 在核实完整解密映射和原厂扩容入口后，会先离线归还分区空间，再回 Android 由原厂程序解密并在挂载前扩容。安装器必须核验文件系统 UUID 和最终容量才会报告成功；容量未达到目标时保留续接状态，不自动格式化。旧式 FDE、非完整映射或缺少原厂扩容能力的设备仍会明确说明原因。

卸载时会重新检查当前 Android 的加密状态、data 所在设备和文件系统工具。**确认未加密、data 直接位于 userdata 且工具支持时，离线检查并扩容 userdata，保留 Android 数据。** ImmortalWrt 系统及配置仍会删除，请先备份需要保留的内容。

无法确认可保留 Android 数据时，安装器先报出具体原因，再询问“无法保留 Android 数据卸载，是否格式化？”。取消不会修改分区或清空 Android 数据；同意后仅生成新的卸载计划。**格式化会清空 Android 应用、账号、照片和内部存储。** 请备份个人文件，并在最终计划中核对数据影响及容量后再确认执行。安装归属不明、布局不符等错误不能通过同意格式化绕过。

确认后保持供电，等待离线卸载及自动重启。如果设备一直停留在原来的 Android，请手动重启一次；已经开始重启时不要反复重启。需要重置时，完成 Android 初始设置、重新启用调试并授权电脑。安装器确认同一设备、Android 启动状态和实际容量后才显示完成。

重置后无线地址变化，或需要从无线改接 USB 时，先完成 Android 初始化、调试和 root，再在保存记录页面展开“更换卸载设备的连接”，刷新并明确选择同一设备后继续。硬件身份不符会被拒绝；连接未变时无需更换。

### 检查空闲空间并扩容 Android

目标设备进入 Android、完成初始化并允许调试和 root 后，在“高级选项”选择“检查空闲空间并扩容 Android”，检查设备或点击“扫描未分配空间”。页面显示磁盘总容量、userdata 容量、全部 GPT 未分配区段及可直接回收容量。这里不是 Android 内部的剩余可用空间。

查看扩容计划后，核对设备、原容量、新容量和数据处理方式。优先保数据扩容：提交新的 GPT 尾部边界，重启让 Android 读取新边界，再验证并按需扩容文件系统。ext4 使用配套工具的在线扩容；F2FS 使用本机 Android 经核验的挂载前工具，必要时临时修改当前 Android boot 的 ramdisk，随后恢复原件。不会在挂载中的 F2FS 上直接执行离线扩容，也不会导出加密密钥。

不支持保数据时会解释原因。只有输入小写 `yes` 才会准备清空数据计划，下一页仍需再次确认。**清空会删除 Android 应用、账号、照片、内部存储，以及 userdata 里面的 ImmortalWrt 镜像；独立 ImmortalWrt 分区不删除。** 原厂 Recovery 负责格式化，不把密文直接当文件系统扩容。保数据执行后仍无法完成时，也必须重新选择和确认，不会自动清空。

执行过程中可能多次重启。清空后请完成 Android 初始化、调试和 root 授权，保留并继续原记录。GPT 已提交或 Recovery 已收到清空请求后，暂停不能撤回设备上的操作。备份包含修改前的 GPT、misc；需要 Android 挂载前维护时另存该槽 boot。恢复记录在完成前不可删除，完成后可在记录管理器导出或删除。

### 暂停、关闭与失败恢复

在“暂停”后的安全边界停止写入，或在失败后从安装记录复核并重试。正在写入时不能安全关闭，窗口会阻止退出。恢复记录保存在本机；换电脑或卸载安装器前，请从记录管理器导出完整事务与备份，并在另一台电脑导入完整恢复目录。恢复记录包含修改前的 GPT、misc 和分区备份；不要手动修改其中的文件。

如果安装器提示恢复记录损坏或设备布局与记录不符，请保留现场备份并导出诊断信息。不要跳过校验强行写入。重新检查设备后，安装器可能要求你重新确认计划。

### 连接与常见问题

#### 第一次使用，从哪里开始？

完整解压固件目录，从根目录启动安装器；点击“选择安装包目录”选择该目录并校验。连接设备、开启 USB 调试并允许调试；选择设备后点击“检查设备”。核对安装方式、写入目标和数据影响后再开始。

#### 没有发现设备，或者同时连接了多台设备？

确认 USB 线支持数据传输，Android 已开启 USB 调试，然后点击“刷新设备”。仍无设备时，尝试更换线缆或 USB 口，并在 Windows 设备管理器中检查 USB 驱动。多台设备会显示在设备列表中，请核对型号和序列号末四位后选择。

#### 无线 ADB 无法连接或需要断开？

要断开某台无线设备，先在列表中选择它，再点击“断开所选无线设备”。USB 设备不能用此按钮断开；任务执行中需要先暂停。重置 Android 后等待重连时，也可在当前页面重新连接原设备的无线 ADB。

#### 显示“等待调试授权”或“离线”？

解锁 Android，允许“USB 调试”请求。没有弹窗时，确认 USB 调试已开启，再重新插拔数据线并刷新。设备正在重启时先等待开机；已有安装任务时保留原记录。

#### 显示“请安装或恢复 Magisk”？

目标设备必须已有 root。没有屏幕的设备可在电脑上用 scrcpy 等工具投影设备画面，在 Magisk 中安装/修补并刷入启动镜像，然后在 Magisk 超级用户中允许 Shell，并将超级用户权限设为“应用和 ADB”。安装器会持续等待，没有时限。

#### 已经安装 Magisk，为什么还在等待 root？

ADB 的 Shell 尚未获得 root 授权。在设备或投影画面中允许 Magisk 的超级用户请求，或把超级用户权限设为“应用和 ADB”；安装器会自动重试。

#### 安装记录丢失了怎么办？

安装记录仅保存在本机。若曾导出，请解压恢复备份后从“继续未完成的安装”导入完整目录；如果原备份也丢失，设备上的卸载检查仍可依靠当前 GPT、启动镜像和系统标记进行，但无法重建过去的安装进度。

#### 什么时候会清空数据？

重装替换已有 ImmortalWrt 及其设置；加密 userdata 必须缩容时会清空 Android；卸载时无法确认可保数据、经你明确同意格式化时会清空 Android；扩容时选择清空数据方案会清空 Android。请以最终安装计划为准，确认备份后再开始。

#### 管理地址是什么？

全新安装的默认管理地址为 `http://192.168.77.1`，SSH 用户名 `root`，默认密码 `root`；安装后请修改密码。更新或临时启动会沿用当前密码。修改过地址时使用实际值。

## English

### Before you start

The installer is a plain firmware directory: extract everything and keep all subdirectories. On Windows run **ImmortalWrt-Installer.exe** at the root; on Linux run **ImmortalWrt-Installer** at the root (for example `./ImmortalWrt-Installer`). Windows needs no separate Python, Node or Rust; Linux needs the system GTK/WebKitGTK runtime libraries used by Tauri 2. Do not copy just the executable.

Back up important files, check that the firmware directory matches your model and keep the device powered. Enable USB debugging in Android, authorize this computer and have Magisk/root ready. Only `DISTRIB_ID='ImmortalWrt'` systems are accepted; the device system directory is `immortalwrt`.

For MU300-series devices checked over wired ADB on Windows, the installer automatically disables only that device's MTP interface and displays a notification, avoiding the stock USB conflict. ADB, USB networking and serial interfaces stay enabled; MTP is not re-enabled. Failure only shows a warning and does not interrupt installation. Wireless ADB skips this workaround.

For wireless ADB only, connect the computer to the device’s network, expand Wireless ADB connection, enter `192.168.0.1` and select Connect. Use the actual address and port if different, for example `192.168.0.1:5555`. Wireless ADB must already be enabled. If Android requires pairing, complete it on the device first. On Linux you can also run `./tools/linux/adb connect 192.168.0.1`; on Windows run `.\tools\adb.exe connect 192.168.0.1`.

Verify the package before inspecting the device. The `launchers/*.sh` command-line entries prefer the bundled `tools/linux/backend/immortalwrt-backend`; without a desktop session you can also use the compatible command-line entry (Python and `requirements-build.txt` dependencies required).

### Choose your purpose

- **Install ImmortalWrt**: first installation into an independent internal partition, or reinstall of an existing internal partition. Unallocated GPT space is used first; Android userdata is shrunk only when needed.
- **Update ImmortalWrt**: update the installed system over SSH while keeping settings, capacity and device firmware.
- **Continue an unfinished installation**: select the original record to resume an interrupted installation or continue after an Android reset.
- **Boot installed ImmortalWrt once**: start the existing system from Android without changing the default. A healthy boot only needs a misc change. A damaged image or storage-layout mismatch produces a repair plan on the same confirmation page; select “Rebuild boot image” for failures not detected automatically. Back up the opposite boot slot and misc, rebuild using a firmware directory matching the installed modules, write and verify boot, then start once. No reinstall or repartitioning is performed.
- **Advanced options**: reinstall an existing internal partition, remove the internal system, reclaim free space, or use a userdata image. **Userdata image installation is experimental and may damage Android F2FS.** Prefer an independent internal partition.

### Storage and capacity

For internal installation, choose the capacity to allocate to ImmortalWrt. Available unallocated space is used first; Android userdata is resized only when needed. The plan shows retained Android space, ImmortalWrt capacity and whether data will be erased.

Leave **Use all allocated ImmortalWrt partition capacity** enabled to fill the chosen allocation. For example, allocating 10 GiB gives ImmortalWrt that 10 GiB without taking additional space from Android.

The graphical installer prefers online F2FS preservation on eMMC and UFS when shrinking is required. Android’s running kernel relocates data through the mounted/decrypted volume, including supported FBE/metadata-encrypted layouts. The installer commits GPT and reboots Android normally to verify both superblocks, UUID, mapping capacity and the reclaimed gap before installation continues. No Android setup or Magisk reinstallation is needed after this path.

Unsupported filesystems, mappings or kernels are explained. If an attempted resize fails, an erase-data fallback is offered only after verifying the filesystem and GPT are unchanged. Type `yes` to generate a new erase-data plan, then review and confirm it separately. Unknown intermediate states require recovery rather than automatic formatting. The original offline erase-data option remains selectable. Existing sufficient unallocated space is always used without shrinking or resetting Android.

After installation, select Restart device or restart manually into ImmortalWrt. The first boot performs offline partition preparation and may take several minutes. The default management address is `http://192.168.77.1`.

### Encrypted userdata and reset

Only the erase-data offline fallback resets Android: **all Android apps, accounts, photos and internal storage will be erased**. Online preservation does not reset Android. Back up personal files first and review the reset warning in the installation plan.

1. Keep power connected and follow the prompt into stock recovery to format and reboot.
2. Complete Android initial setup.
3. Enable developer options and USB debugging, authorize this computer and grant root.
4. Open Continue an unfinished installation and select the original record. Existing root continues automatically; otherwise restore Magisk and allow the root request.

Once installed, open ImmortalWrt, check the management page and reconfigure wireless as needed. Installation records and backups remain locally.

### Updates and automatic restart

Updates require the same kernel and ImmortalWrt system version; cross-kernel or cross-version upgrades are not supported. Enter the management address and SSH root password, inspect the device and confirm the update plan. The update uses the device’s local update script over SSH and keeps settings, partition capacity and device firmware. Writes are verified, then the device restarts. Completion requires a new boot identity, matching hardware and actual filesystem capacity.

### Remove internal ImmortalWrt and return space

First export needed configuration from the ImmortalWrt management page, then return to rooted Android using the device’s system switch, enable debugging and authorize this computer. Under Advanced options, choose Uninstall and return space, inspect the device and review the plan.

**Original installation records are not mandatory.** The installer verifies the current partition table, boot image and installed-system markers. Only an ImmortalWrt partition immediately after userdata can return its capacity to Android; other free space is not merged. A nonadjacent partition becomes unallocated without enlarging Android. Review Android capacity, Space returned to Android and Space released as unallocated. Uncertain ownership or boundaries stop removal; a partition name alone is insufficient. A new removal record and backups are created before execution. Keep them for recovery.

FBE plus metadata-encrypted F2FS can preserve Android data when the complete decrypted mapping and stock pre-mount growth route are identified. The offline worker returns the proven partition space, then stock Android decrypts and grows F2FS before mounting. Completion requires the original filesystem UUID and final capacity. A shortfall stays resumable and never silently triggers formatting.

Removal rechecks current Android encryption, the data device and filesystem tools. **Confirmed unencrypted data directly on userdata with supported tools is checked and grown offline while preserving Android data.** ImmortalWrt and its settings are still deleted. Back up what you need first.

If preservation cannot be confirmed, the installer reports the reason and asks “Cannot preserve Android data. Format instead?”. Cancel does not change partitions or erase Android data. Agreeing only creates a new removal plan. **Formatting erases Android apps, accounts, photos and internal storage.** Back up personal files, review the capacity and data impact, then confirm the final plan. Uncertain installation ownership or mismatched layouts cannot be bypassed by agreeing to format.

Keep power connected after confirmation and wait for offline removal and automatic restart. If the original Android session never restarts, restart it once. Avoid repeated restarts once removal has begun. After a required reset, finish Android setup, enable debugging and authorize the computer. Completion requires verification of the same device, Android boot and actual capacity.

If the wireless address changed after reset or you switched to USB, finish Android setup, debugging and root. On the saved-record page, expand Change removal device connection, refresh and explicitly select the same device before continuing. A different hardware identity is rejected. No selection is needed if the connection did not change.

### Inspect free space and expand Android

Boot the target into initialized, rooted Android and allow debugging. Under Advanced options choose Inspect free space and expand Android, then inspect the device or scan unallocated space. The view shows disk size, userdata size, GPT gaps and directly reclaimable capacity. This is not the free space inside Android's filesystem.

Review the device, old/new capacities and data handling. Preservation is preferred: commit the enlarged GPT boundary, restart Android to load it, then verify and grow the filesystem if needed. Ext4 uses the package's online resize tool. F2FS uses verified stock Android pre-mount tools; a temporary ramdisk hook may be installed in the current Android boot and the original is restored afterwards. Mounted F2FS is never passed to an offline resizer, and encryption keys are never exported.

If preservation is unsupported, the reason is shown. Type lowercase `yes` to prepare an erase-data plan and confirm it separately on the next page. **Resetting erases Android apps, accounts, photos, internal storage and any ImmortalWrt image inside userdata. Separate ImmortalWrt partitions remain.** Stock recovery formats the data; ciphertext is never resized as a filesystem. A later preservation failure still requires this explicit reset decision.

Several restarts may be required. After a reset, finish Android setup, debugging and root, and continue the original record. Pausing cannot undo a committed GPT change or an armed recovery request. Backups contain the original GPT and misc, plus the Android-slot boot only if pre-mount maintenance needs it. Pending expansion recovery records cannot be deleted. Export or delete completed records through record management.

### Recovery and results

Pause at a safe boundary, or retry from the installation record after a failure. Closing is blocked while a write is in progress. Recovery records are stored locally. Export complete transactions and backups from the record manager before changing computers or uninstalling the installer, then import the complete recovery directory on the other computer. Records contain the original GPT, misc and partition backups; do not edit them manually.

If the installer reports a damaged record or a layout that differs from the record, keep the backups and copy diagnostics. Do not skip verification and force a write. After re-inspecting the device, the installer may require you to confirm the plan again.

### Connection and troubleshooting

#### Where should a beginner start?

Extract the complete firmware directory, start the installer at its root, choose the package folder and verify it. Connect the device, enable USB debugging and authorize this computer. Select the device and inspect it. Review the method, write target and data impact before starting.

#### No devices, or several devices connected?

Use a data-capable USB cable, enable Android USB debugging and select Refresh devices. If the list stays empty, try another cable or USB port and check the USB driver in Windows Device Manager. With multiple devices, check the model and last four serial characters before selecting one.

#### Wireless ADB will not connect or needs disconnecting?

To disconnect one wireless device, select it in the list and choose Disconnect selected wireless device. This button cannot disconnect USB devices. Pause an active task first. While waiting for Android after a reset, the current page also lets you reconnect the original device’s wireless ADB.

#### Awaiting debugging authorization, or offline?

Unlock Android and allow the USB debugging request. If no prompt appears, confirm debugging is enabled, reconnect the cable and refresh. Wait for startup if the device is restarting. Keep the original record for an installation already in progress.

#### The installer says “Install or restore Magisk”?

The target must be rooted. On a screenless device, project the device’s virtual screen over ADB (for example with scrcpy), patch and flash its boot image in Magisk, then allow Shell under Superuser and set Superuser access to Apps and ADB. The installer waits without a deadline.

#### Magisk is installed, but root is still pending?

The ADB shell has not been granted root. Allow the Magisk Superuser request on the device or in the projected screen, or set Superuser access to Apps and ADB; the installer retries automatically.

#### What if my installation record is missing?

Installation records exist only on this computer. If you exported a recovery backup, extract it and import the complete directory from Continue an unfinished installation. If that backup is also lost, device-based removal can still inspect the current GPT, boot image and system markers, but earlier installation progress cannot be reconstructed.

#### When is data erased?

Reinstallation replaces existing ImmortalWrt and its settings. An explicitly selected offline erase-data shrink resets Android. Removal resets Android only when data preservation cannot be confirmed and you explicitly approve formatting. Expansion resets Android only for a separately confirmed erase-data plan. Review the final plan and back up data before confirming.

#### What is the management address?

A fresh installation defaults to `http://192.168.77.1`, SSH user `root` and default password `root`; change the password after signing in. Updates and one-time boots keep the current password. Use the actual address if it was changed.
