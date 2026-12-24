"""Repository adapters call existing installation code, never frontend shell."""
from contextlib import contextmanager, redirect_stdout, redirect_stderr
import hashlib
import importlib.util
import json
from pathlib import Path
import re
import secrets
import shlex
from types import SimpleNamespace

from . import gpt, storage as storage_io
from .state import Pending, RecoveryRequired, atomic_json, sha
from .transport import Adb, push_chunks
from .boot_image import boot_installed_mu300
from . import boot_recovery
from .mu300_update import update_mu300
from .diagnostics import DebugStream, traced
from .model_compat import mu300_android, mu300_runtime, require_approval


def load(path, name):
    path = Path(path).resolve()
    spec = importlib.util.spec_from_file_location(name, path)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


@contextmanager
def debug_output(context):
    stream = DebugStream(context)
    try:
        with redirect_stdout(stream), redirect_stderr(stream):
            yield
    finally:
        stream.flush()


def args_for(record, directory):
    choices = record['choices']
    selected_gib = record['plan']['immortalwrt_bytes'] / (1 << 30) if choices['method'] in ('part','image') else choices.get('size_gib',4)
    return SimpleNamespace(y=True, apn='', ssid=None, wifi_key=record.get('secrets', {}).get('wifi_key', ''), grow_fs=choices.get('grow', True),
                           part_size=str(selected_gib), image_size=str(selected_gib),
                           size=str(selected_gib), format_userdata=record['plan'].get('wipe', False),
                           tf=False, data=choices['method'] == 'image',
                           part=choices['method'] == 'part', reinstall_part=choices['method'] == 'reinstall',
                           boot_immortalwrt=choices['method'] == 'boot', resume=False, resume_part=None,
                           transaction=None, backup_dir=str(directory / 'legacy-backups'), probe=False,
                           serial=record['device']['serial'], adb=None, host=choices.get('host'))


def installation_committed(record):
    """Only final, verified effects can bypass the initial Android plan.

    A stage-one boot selection is not a final installation. Legacy two-stage
    records must still use their geometry/token-aware resume implementation.
    """
    method = record['choices']['method']
    if record.get('legacy') or record['plan'].get('method') != method:
        return False
    done = {name for name, value in record['effects'].items() if value['state'] == 'done'}
    if method == 'update':
        return 'update-commit' in done
    if record['package']['adapter'] != 'mu300':
        raise ValueError('Only MU300 installation records are supported / 仅支持 MU300 安装记录')
    return (
            method == 'boot' and 'misc-trial' in done or
            method in ('part', 'reinstall', 'image') and any(name.startswith('boot-and-misc-') for name in done))


class Adapter:
    def __init__(self, package, context=None):
        if package.get('adapter') != 'mu300':
            raise ValueError('Only MU300 packages are supported; E5 packages were removed / 仅支持 MU300 安装包，已移除 E5 支持')
        self.package = package
        self.root = Path(package['path'])
        self.kind = 'mu300'
        self.ctx = context
        self.legacy = load(self.root / 'ImmortalWrt-Installer.py', '_installer_' + secrets.token_hex(4))
        self.legacy.GUI = self
        # Older package helpers may still implement a terminal confirmation.
        # Bind confirmation to the coordinator; never read its NDJSON stdin.
        self.legacy.confirm = self.confirm_legacy
        self.legacy.input = self.console_input_unavailable
        self.legacy.package_root = lambda: self.root
        self.legacy._storage = storage_io
        self.legacy.android_profile = self.confirm_mu300_model
        # Override older compatible packages too: no legacy binary codec
        # or second full device backup may run behind the GUI coordinator.
        self.legacy.Android.read = lambda android, command:self.read_legacy(android, command)
        self.legacy.Android.backup = lambda android, path, storage:self.backup_legacy(android, path, storage)
        self.adb = None
        self.password = ''
        self.expected_ssh_key = None
        self.usb_prepared = set()
        if self.ctx:
            original = self.legacy.Android.call
            def observed(android, *args, **kwargs):
                return traced(self.ctx, 'legacy ADB '+shlex.join(map(str,args)),
                              lambda:original(android, *args, **kwargs), output=False)
            self.legacy.Android.call = observed

    def confirm_legacy(self, *_args, **_kwargs):
        if not self.ctx or self.legacy.GUI is not self:
            raise RecoveryRequired('GUI confirmation context is unavailable / 图形界面确认上下文不可用，已停止')
        self.ctx.boundary()
        return True

    def confirm_mu300_model(self, text, platform=''):
        names = text.strip().splitlines()
        model, board = names[0] if names else '', names[1] if len(names)>1 else ''
        profile, warning = mu300_android(model, board, platform, self.package['profile'])
        if warning:
            if not self.ctx:
                raise ValueError('Review and confirm the model warning in the installation plan / 请先在安装计划中输入 yes 确认机型差异')
            actual = dict(self.ctx.record['device'],model=model,board=board,platform=platform,
                          profile=profile,model_mismatch=warning)
            require_approval(self.ctx.record,actual)
        return profile

    def confirm_update_profile(self, profile):
        if not self.ctx:
            raise ValueError('Review the model warning in the update plan / 请先确认更新计划中的机型警告')
        actual = dict(self.ctx.record['device'], profile=profile, model=profile.upper(),
                      model_mismatch=mu300_runtime(profile,self.package['profile']))
        require_approval(self.ctx.record, actual)

    def console_input_unavailable(self, *_args, **_kwargs):
        raise RecoveryRequired('A required GUI option is missing; console input is unavailable / 缺少必要的图形界面参数，已停止；请返回安装计划检查选项')

    def stage(self, stage, status='running', **details):
        if self.ctx:
            self.ctx.stage(stage, status, **details)

    def transfer(self, name, done, total, since):
        if self.ctx:
            self.ctx.transfer(name, done, total, since)

    def run_tool(self, script, *arguments):
        from .helpers import run_helper
        return run_helper(self.ctx, self.root, script, arguments)

    def action(self, name, operation, retry_safe=False):
        if not self.ctx:
            raise ValueError('Writes are unavailable during a probe')
        if self.ctx.record.get('legacy') and name in ('bootchain-sync', 'misc-trial'):
            state = json.loads(Path(self.ctx.record['legacy']).read_text(encoding='utf-8'))
            name += '-' + state.get('phase', state.get('state', 'unknown'))
        result = self.ctx.effect(name, operation, retry_safe=retry_safe)
        if name == 'update-commit':
            self.stage('immortalwrt_boot','waiting_device',reboot_manually=False,
                       host=self.ctx.record['choices'].get('host'))
        return result

    def saved(self, path, record):
        if self.ctx:
            self.ctx.legacy_record(path, record)

    def validate_plan(self, target, wipe=False, capacity=None, gap_start=None):
        plan = self.ctx.record['plan']
        if (target != plan['target'] or bool(wipe) != bool(plan['wipe']) or
                capacity is not None and capacity != plan['immortalwrt_bytes'] or
                gap_start is not None and gap_start != plan.get('gap_start')):
            raise ValueError('Actual installation path differs from the confirmed plan; nothing further written / 实际安装路径与已确认计划不一致，已停止后续写入')

    def backup_base(self):
        return str(self.ctx.directory)

    def read_legacy(self, android, command):
        if not self.adb or android.serial != self.adb.serial:
            raise ValueError('Binary read device differs from the selected device')
        return self.adb.read(command)

    def backup_legacy(self, android, directory, storage):
        import shutil
        if not self.ctx or not self.adb or android.serial != self.ctx.record['device']['serial']:
            raise ValueError('Backup device differs from the saved transaction')
        expected=self.ctx.record['device']['storage']
        if any(storage.get(k)!=expected.get(k) for k in ('CID','NODE','START','SIZE','DISK_SIZE')):
            raise ValueError('Storage changed since the verified backup / 分区与已校验备份不一致')
        directory=Path(directory).resolve()
        if not directory.is_relative_to(self.ctx.directory.resolve()):
            raise ValueError('Legacy backup directory is outside the transaction')
        self.backup(self.ctx.record['device'])
        source=self.ctx.directory/'backup'
        sums=json.loads((source/'checksums.json').read_text())
        mapping={'misc-head.bin':'misc.bin','gpt-first.bin':'gpt-first.bin','gpt-last.bin':'gpt-last.bin'}
        mapping.update({f'{name}_{slot}.img':f'{name}_{slot}.bin' for name in ('boot','uboot','sml','teecfg','trustos','vbmeta') for slot in ('a','b')})
        if any(name not in sums or sha(source/name)!=sums[name] for name in mapping.values()):
            raise ValueError('Verified backup is incomplete or damaged / 已校验备份缺失或损坏')
        snapshots = {}
        if self.ctx.record.get('online_shrink'):
            from .online_shrink import OnlineShrink
            names = ('gpt-first.bin', 'gpt-last.bin')
            original = tuple((source/name).read_bytes() for name in names)
            snapshots = dict(zip(names, OnlineShrink(self).installation_gpt(original)))
        directory.mkdir(parents=True,exist_ok=False)
        atomic_json(directory/'identity.json',{**storage,'serial':android.serial,'android_slot':android.slot})
        copied_sums = {}
        for target,name in mapping.items():
            self.ctx.boundary()
            if name in snapshots:
                # The legacy preflight needs today's approved GPT; the main
                # backup remains the pre-resize recovery/uninstall baseline.
                (directory/target).write_bytes(snapshots[name])
                expected_sum = hashlib.sha256(snapshots[name]).hexdigest()
            else:
                shutil.copyfile(source/name,directory/target)
                expected_sum = sums[name]
            if sha(directory/target)!=expected_sum:raise ValueError('Legacy backup copy checksum mismatch')
            copied_sums[target] = expected_sum
        (directory/'SHA256SUMS').write_text(''.join(h+'  '+target+'\n' for target,h in copied_sums.items()),encoding='utf-8')
        self.ctx.log('Reused verified computer backups for the compatible installer; no second device backup',scope='backup')

    def wait_android(self, *_):
        self.stage('android_boot', 'waiting_device')
        raise Pending()

    def reboot(self):
        # Persist expected loss of transport BEFORE sending reboot.
        self.stage('android_boot' if self.ctx.record['plan'].get('two_stage') else 'immortalwrt_boot',
                   'waiting_device', reboot_manually=False)

    def push(self, call, shell, local, remote):
        return push_chunks(call, shell, local, remote, self.ctx)

    def validate_ssh(self, client):
        fingerprint = hashlib.sha256(client.get_transport().get_remote_server_key().asbytes()).hexdigest()
        if self.expected_ssh_key and fingerprint != self.expected_ssh_key:
            raise ValueError('SSH device identity changed / SSH 设备身份改变')
        if self.ctx and self.ctx.record['choices']['method'] == 'update':
            _, out, _ = client.exec_command('cat /proc/sys/kernel/random/boot_id', timeout=15)
            boot_id = out.read().decode().strip()
            if out.channel.recv_exit_status() or not re.fullmatch(r'[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}',boot_id):
                raise ValueError('Cannot establish pre-update boot identity / 无法确认更新前的启动标识')
            self.ctx.record['update_boot_id'] = boot_id
            self.ctx.store.save(self.ctx.record)
            self.stage('transfer_install')
        return fingerprint

    def connect_ssh(self,client,address,password):
        from .ssh_runtime import connect_ssh
        return connect_ssh(client,address,password)

    def bind(self, serial):
        self.adb = Adb(self.root, serial)
        self.adb.context = self.ctx
        self.adb.notice = getattr(self, 'notice', None)

    def probe(self, serial, method='part', *, gpt_scan=True):
        if method not in ('part', 'reinstall', 'image', 'boot', 'uninstall', 'expand'):
            raise ValueError('Unsupported Android installation method / 不支持的 Android 安装方式')
        self.bind(serial)
        devices = self.adb.devices()
        entry = next((d for d in devices if d['serial'] == serial), None)
        if not entry:
            return {'serial': serial, 'readiness': 'android_boot'}
        if entry['state'] != 'device':
            return {'serial': serial, 'readiness': 'debug_authorization' if entry['state'] == 'unauthorized' else 'android_boot'}
        properties = self.adb.properties()
        device = {'serial': serial, 'model': properties['ro.product.model'],
                  'board': properties['ro.product.device'], 'system': 'Android',
                  'slot': properties['ro.boot.slot_suffix'], 'root': False, 'readiness': 'android_boot'}
        device['boot_id'] = self.adb.shell('cat /proc/sys/kernel/random/boot_id').strip()
        if properties['sys.boot_completed'] != '1':
            return device
        initialized = self.adb.shell('settings get secure user_setup_complete').strip()
        if initialized == '0':
            device['readiness'] = 'android_setup'
            return device
        status = self.adb.root_status()
        device.update(root=status == 'ready', readiness=status)
        if status != 'ready':
            return device
        device['platform'] = properties['ro.board.platform']
        device['profile'], warning = mu300_android(device['model'],device['board'],device['platform'],self.package['profile'])
        if warning: device['model_mismatch'] = warning
        # Trial boot uses only the boot signature, boot-chain check and misc.
        # Do not access the root filesystem to detect an installation.
        script = storage_io.inventory_script(self.root, self.kind)
        text = self.adb.shell(script, root=True)
        storage = storage_io.parse_inventory(text)
        encrypted = properties['ro.crypto.state'] == 'encrypted' or properties['ro.crypto.type'] in ('file', 'block') or storage['SOURCE'].startswith(('/dev/block/dm-', '/dev/mapper/'))
        device.update(cid=storage['CID'], storage=storage, encrypted=encrypted,
                      encryption_state=properties['ro.crypto.state'], encryption_type=properties['ro.crypto.type'],
                      existing=bool(storage.get('ROOT')),
                      userdata_bytes=storage['SIZE']*512, free_bytes=storage['FREE']*1024)
        if storage.get('ROOT'):
            node = storage['ROOT']
            storage['ROOT_START'], storage['ROOT_SIZE'] = map(int, self.adb.shell('cat /sys/class/block/'+node+'/start /sys/class/block/'+node+'/size', root=True).split())
        if method != 'boot' and gpt_scan:
            space = self.read_gpt(storage)
            device['gpt'] = {k: v for k, v in space.items() if k not in ('first', 'last')}
            if method == 'uninstall' and not storage.get('ROOT'):
                from .mu300_region import discover, LAYOUT
                region = discover(self, device, space)
                if region:
                    storage.update(ROOT=storage_io.disk_node(storage['NODE']), ROOT_LAYOUT=LAYOUT,
                                   ROOT_START=region['start'], ROOT_SIZE=region['end']-region['start']+1)
                    device['existing'] = True
            if method == 'expand':
                from .expand_space import inspect_space
                _,device['space'] = inspect_space(self,device,space)
        if self.ctx:
            require_approval(self.ctx.record, device)
            self.prepare_transport(device)
        return device

    def prepare_transport(self, device):
        """Run after confirmed identity/root checks, before backups or writes."""
        record = self.ctx.record
        key = (device['serial'], device.get('boot_id'))
        if key in self.usb_prepared or record.get('unsafe'):
            return
        # Never interrupt a detached maintenance writer or a post-write boot
        # verification merely to change USB functions on a resumed operation.
        if record.get('stage') in ('immortalwrt_boot', 'verify_capacity', 'uninstall_offline', 'expand_offline', 'verify_android'):
            return
        if record.get('online_shrink', {}).get('state') in ('started', 'gpt-committed'):
            return
        expected = record['device']
        if any(device.get(k) != expected.get(k) for k in ('cid', 'profile', 'slot')):
            raise RecoveryRequired('Device identity changed before USB preparation / USB 准备前设备身份发生变化，请重新检查')
        from .usb_config import prepare
        prepare(self.adb, device.get('boot_id'), notify=getattr(self, 'notice', None), boundary=self.ctx.boundary)
        self.usb_prepared.add(key)

    def read_gpt(self, storage):
        disk = '/dev/block/' + storage_io.disk_node(storage['NODE'])
        sectors = storage['DISK_SIZE']
        primary_command, backup_command = storage_io.gpt_header_commands(storage)
        primary = self.adb.read(primary_command)
        backup = self.adb.read(backup_command)
        front, tail = gpt.gpt_backup_layout(primary, backup, sectors)
        first = self.adb.read(f'dd if={disk} bs=512 count={front} 2>/dev/null')
        last = self.adb.read(f'dd if={disk} bs=512 skip={tail} count={sectors-tail} 2>/dev/null')
        space = gpt.gpt_space(first, last, sectors)
        # Retain unlisted old filesystems rather than declaring their gap free.
        safe = []; signatures = []
        for start, size in space['gaps']:
            candidates = {start}
            # Match Android.gpt exactly: old MU300 roots may sit at a raw
            # offset inside a GPT gap, rather than at its first sector.
            end = max(p['end'] for p in space['parts'])
            candidates.update(offset for offset in (27762098176//512, (end//4096+1)*4096)
                              if start <= offset and offset+4 <= start+size)
            occupied = False
            for offset in sorted(candidates):
                raw = self.adb.read(f'dd if={disk} bs=512 skip={offset} count=4 2>/dev/null')
                if len(raw) != 2048:
                    raise ValueError('Incomplete free-space signature read')
                kind = 'ext4' if raw[1080:1082] == b'\x53\xef' else 'f2fs' if raw[1024:1028] == bytes.fromhex('1020f5f2') else None
                if kind:
                    signatures.append({'offset':offset,'kind':kind})
                    occupied = True
            if not occupied:
                safe.append((start, size))
        space.update(first=first, last=last, safe_gaps=safe, gap_signatures=signatures,
                     largest=max((size for _, size in safe), default=0) if space['empty'] else 0)
        return space

    def backup(self, device):
        destination = self.ctx.directory / 'backup'
        if 'backup' in self.ctx.record['completed']:
            sums = json.loads((destination/'checksums.json').read_text())
            if not sums or any(sha(destination/n) != h for n, h in sums.items()):
                raise ValueError('Computer backup is damaged / 电脑备份损坏')
            return
        self.stage('backup')
        destination.mkdir(parents=True, exist_ok=True)
        storage = device['storage']
        space = self.read_gpt(storage)
        (destination/'gpt-first.bin').write_bytes(space['first'])
        (destination/'gpt-last.bin').write_bytes(space['last'])
        atomic_json(destination/'identity.json', device)
        try:
            cohort = ('boot', 'uboot', 'sml', 'teecfg', 'trustos', 'vbmeta')
            for name in ['misc'] + [f'{n}_{slot}' for n in cohort for slot in ('a', 'b')]:
                self.ctx.boundary()
                self.adb.backup_partition(name, destination/(name+'.bin'), self.ctx)
        finally:
            self.adb.cleanup_backup(self.ctx)
        atomic_json(destination/'checksums.json', {p.name: sha(p) for p in destination.iterdir() if p.is_file() and p.name != 'checksums.json'})
        self.ctx.record['completed'].append('backup')
        self.ctx.store.save(self.ctx.record)

    def execute(self):
        record = self.ctx.record
        choices = record['choices']
        method = choices['method']
        if method not in ('part', 'reinstall', 'image', 'boot', 'update') or record['plan'].get('method') != method:
            raise RecoveryRequired('Installation method differs from the saved plan / 安装方式与已保存计划不一致，已停止')
        a = args_for(record, self.ctx.directory)
        if method != 'update':
            self.bind(record['device']['serial'])
            a.adb = self.adb.exe
        self.expected_ssh_key = record['device'].get('ssh_key')
        with debug_output(self.ctx):
            if method == 'update':
                self.stage('transfer_install')
                # Older compatible package entries reject the hidden
                # eMMC layout. Use the shared update path for those entries too.
                return update_mu300(vars(self.legacy), a, self.root)
            self.probe(record['device']['serial'], method)
            if record.get('legacy'):
                self.stage('recheck')
                saved = json.loads(Path(record['legacy']).read_text(encoding='utf-8'))
                if saved.get('state') == 'installed':
                    # Host checkpoint follows root, boot and misc verification.
                    # A preparation token no longer occupies the formatted root.
                    # Recheck hardware/geometry, then wait for the installed OS;
                    # never pass an installed root back to a preparation writer.
                    actual = self.probe(record['device']['serial'], method)
                    expected = saved['storage']
                    current = actual['storage']
                    if (actual['cid'] != expected['CID'] or actual['slot'].removeprefix('_') != saved['android_slot'] or
                            current.get('ROOT_START') != expected['START']+saved['target'] or current.get('ROOT_SIZE') != saved['need']):
                        raise RecoveryRequired('Installed partition differs from saved geometry / 已安装分区与记录不一致')
                    return None
                a.part = False
                a.resume = True
                a.transaction = record['legacy']
                return self.legacy.install(a, self.root, json.loads((self.root/'desktop/manifest.json').read_text()))
            if installation_committed(record):
                # Final selection is after image/root readback in the legacy
                # installers. A crash before the coordinator's next checkpoint
                # must only wait for boot, never replay the full entrypoint.
                return None
            if method == 'boot':
                info = record['plan'].get('boot_check')
                actual = self.probe(record['device']['serial'], 'boot')
                if (actual.get('cid') != record['device']['cid'] or actual.get('slot') != record['device']['slot']):
                    raise RecoveryRequired('Device or Android slot changed / 设备身份或 Android 槽位发生变化')
                if info is None:
                    info, _ = boot_recovery.prepare(self, actual)
                    if info['required']:
                        raise RecoveryRequired('Review a new boot plan to confirm boot repair / 请重新检查临时启动计划，确认启动镜像修复')
                if not info['required'] and boot_recovery.digest_device(self.adb, info['target']) != info['before_sha256']:
                    raise RecoveryRequired('Boot changed since review; inspect again / 确认后启动镜像发生变化，请重新检查')
                repair = (lambda:boot_recovery.repair(self, actual, info)) if info['required'] else None
                self.stage('prepare')
                return self.boot_mu300(a, repair=repair)
            # A whole initial run must never be replayed after a write started.
            # Explicit prepared records are the only entry into destructive resume.
            if any(not name.startswith('backup') for name in record['effects']):
                raise RecoveryRequired('Interrupted installation has no verified resume marker; export backups for recovery / 写入中断且无可验证续装标记，请导出备份进行恢复')
            self.backup(record['device'])
            self.stage('prepare')
            return self.legacy.install(a, self.root, json.loads((self.root/'desktop/manifest.json').read_text()))

    def boot_mu300(self,args,*,repair=None):
        return boot_installed_mu300(vars(self.legacy),self.legacy.Android(args),self.root,repair=repair)
