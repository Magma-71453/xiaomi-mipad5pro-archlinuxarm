// elish-usb-notify@elish
// GNOME Shell 51 extension: toast notifications for USB device plug/unplug.
// Watches `udevadm monitor --udev --subsystem-match=usb --subsystem-match=input`,
// merges multi-interface uevents per physical USB device, debounces for 1.2s,
// handles only add/remove (ignores change/move/bind noise), dedups inserts per
// physical port for 60s, and confirms sysfs removal before disconnect toasts.
// Classifies the device (mouse/keyboard/storage/net/camera/fingerprint/HID) and
// shows Main.notify(title, body). Also emits org.elish.UsbNotify.Notified on the
// session bus (purely for logging/automated verification, no extra toast).
//
// Switches (live via GSettings org.elish.usb-notify, schema fallback JSON):
//   enabled (master), notify-insert, notify-remove (all bool, default true).
// Fallback only if GSettings schema is missing:/n// /etc/elish/usb-notify.json {"enabled": true, "notifyDisconnect": true}.

import GLib from 'gi://GLib';
import Gio from 'gi://Gio';

import * as Main from 'resource:///org/gnome/shell/ui/main.js';
import {Extension} from 'resource:///org/gnome/shell/extensions/extension.js';

const CONFIG_PATH = '/etc/elish/usb-notify.json';
const USER_CONFIG_PATH = GLib.build_filenamev([GLib.get_home_dir(), '.config', 'elish', 'usb-notify.json']);
const DEBOUNCE_MS = 1200;
const SAME_DEVICE_COOLDOWN_US = 60 * 1000 * 1000; // 60s per physical USB port (also dedups 5s bursts)
const REMOVE_COOLDOWN_US = 10 * 1000 * 1000; // per physical device, never a global gap dropping other devices
const INFO_CACHE_TTL_US = 30 * 60 * 1000 * 1000; // 30 min

function readSmallFile(path) {
    try {
        if (!path || !GLib.file_test(path, GLib.FileTest.EXISTS))
            return '';
        const [ok, contents] = GLib.file_get_contents(path);
        if (!ok)
            return '';
        const bytes = contents instanceof Uint8Array ? new TextDecoder().decode(contents) : String(contents);
        return bytes.trim();
    } catch (_e) {
        return '';
    }
}

function queryUdevProps(syspath) {
    const out = {};
    try {
        const proc = Gio.Subprocess.new(
            ['udevadm', 'info', '-q', 'property', '-p', syspath],
            Gio.SubprocessFlags.STDOUT_PIPE | Gio.SubprocessFlags.STDERR_SILENCE);
        const [, stdout] = proc.communicate_utf8(null, null);
        if (stdout) {
            for (const line of String(stdout).split('\n')) {
                const eq = line.indexOf('=');
                if (eq > 0)
                    out[line.slice(0, eq)] = line.slice(eq + 1).trim();
            }
        }
    } catch (_e) {
        // Device disappeared between uevent and lookup; ignore.
    }
    return out;
}

function fmtHex(v) {
    if (!v)
        return '';
    const clean = v.toLowerCase().replace(/^0x/, '').replace(/[^0-9a-f]/g, '');
    if (!clean || /^0+$/.test(clean))
        return '';
    return clean.padStart(4, '0').slice(-4).toUpperCase();
}

export default class ElishUsbNotifyExtension extends Extension {
    enable() {
        this._active = true;
        this._proc = null;
        this._stream = null;
        this._restartId = 0;
        this._flushId = 0;
        this._addGroups = new Map();    // groupKey -> Set of devpaths
        this._remGroups = new Map();    // groupKey -> Set of devpaths
        this._groupInfo = new Map();    // groupKey -> last known device info object
        this._lastAddUs = new Map();    // groupKey -> monotonic us
        this._lastRemoveUs = new Map(); // groupKey -> monotonic us
        this._settings = {enabled: true, notifyInsert: true, notifyRemove: true, notifyDisconnect: true};
        this._configMonitor = null;
        this._gsettings = null;
        this._gsettingsChangedId = 0;
        this._useGSettings = false;

        this._loadConfig();
        this._watchConfig();
        this._connectBus();

        this._startMonitor();
        console.log('[elish-usb-notify] enabled (toast notifications active)');
    }

    disable() {
        this._active = false;
        if (this._flushId) {
            GLib.source_remove(this._flushId);
            this._flushId = 0;
        }
        if (this._restartId) {
            GLib.source_remove(this._restartId);
            this._restartId = 0;
        }
        if (this._configMonitor) {
            try { this._configMonitor.cancel(); } catch (_e) {}
            this._configMonitor = null;
        }
        if (this._gsettings) {
            if (this._gsettingsChangedId) {
                try { this._gsettings.disconnect(this._gsettingsChangedId); } catch (_e) {}
                this._gsettingsChangedId = 0;
            }
            this._gsettings = null;
        }
        this._useGSettings = false;
        this._stopMonitor();
        this._addGroups.clear();
        this._remGroups.clear();
        this._groupInfo.clear();
        this._lastAddUs.clear();
        this._lastRemoveUs.clear();
        this._bus = null;
        console.log('[elish-usb-notify] disabled');
    }

    _connectBus() {
        try {
            this._bus = Gio.bus_get_sync(Gio.BusType.SESSION, null);
        } catch (_e) {
            this._bus = null;
        }
    }

    _loadConfig() {
        // Prefer GSettings schema when installed; fall back to JSON otherwise.
        const source = Gio.SettingsSchemaSource.get_default();
        let schema = source ? source.lookup('org.elish.usb-notify', true) : null;
        if (!schema) {
            // Gio caches get_default() for the process lifetime; if schema was
            // installed after gnome-shell started, load a fresh directory source.
            try {
                const freshSource = Gio.SettingsSchemaSource.new_from_directory(
                    '/usr/share/glib-2.0/schemas', source, true);
                schema = freshSource ? freshSource.lookup('org.elish.usb-notify', true) : null;
            } catch (_e) {}
        }
        if (schema) {
            if (!this._gsettings) {
                try {
                    this._gsettings = new Gio.Settings({settings_schema: schema});
                    this._gsettingsChangedId = this._gsettings.connect('changed', () => {
                        if (this._active) {
                            this._loadConfig();
                            console.log(`[elish-usb-notify] gsettings changed live: enabled=${this._settings.enabled} insert=${this._settings.notifyInsert} remove=${this._settings.notifyRemove}`);
                        }
                    });
                    console.log('[elish-usb-notify] using GSettings org.elish.usb-notify (live changed signal connected)');
                } catch (e) {
                    logError(e, 'elish-usb-notify: Gio.Settings init failed');
                    this._gsettings = null;
                }
            }
            if (this._gsettings) {
                this._useGSettings = true;
                const enabled = this._gsettings.get_boolean('enabled');
                const notifyInsert = this._gsettings.get_boolean('notify-insert');
                const notifyRemove = this._gsettings.get_boolean('notify-remove');
                this._settings = {
                    enabled,
                    notifyInsert,
                    notifyRemove,
                    notifyDisconnect: notifyRemove,
                };
                return;
            }
        }

        this._useGSettings = false;
        this._settings = {enabled: true, notifyInsert: true, notifyRemove: true, notifyDisconnect: true};
        for (const p of [CONFIG_PATH, USER_CONFIG_PATH]) {
            const raw = readSmallFile(p);
            if (!raw)
                continue;
            try {
                const obj = JSON.parse(raw);
                if (typeof obj.enabled === 'boolean')
                    this._settings.enabled = obj.enabled;
                if (typeof obj.notifyInsert === 'boolean')
                    this._settings.notifyInsert = obj.notifyInsert;
                if (typeof obj.notify-insert === 'boolean')
                    this._settings.notifyInsert = obj['notify-insert'];
                if (typeof obj.notifyRemove === 'boolean')
                    this._settings.notifyRemove = obj.notifyRemove;
                if (typeof obj.notifyDisconnect === 'boolean') {
                    this._settings.notifyRemove = obj.notifyDisconnect;
                    this._settings.notifyDisconnect = obj.notifyDisconnect;
                }
            } catch (_e) {
                // Ignore malformed JSON and keep current settings.
            }
        }
        this._settings.notifyDisconnect = this._settings.notifyRemove;
    }

    _watchConfig() {
        if (this._useGSettings)
            return; // GSettings 'changed' signal handles live updates without file monitor.
        try {
            if (!GLib.file_test(CONFIG_PATH, GLib.FileTest.EXISTS))
                GLib.file_set_contents(CONFIG_PATH, '{"enabled": true, "notifyDisconnect": true}\n');
            const file = Gio.File.new_for_path(CONFIG_PATH);
            this._configMonitor = file.monitor(Gio.FileMonitorFlags.NONE, null);
            this._configMonitor.connect('changed', () => {
                if (this._active)
                    this._loadConfig();
            });
        } catch (_e) {
            this._configMonitor = null;
        }
    }

    _startMonitor() {
        if (!this._active)
            return;
        try {
            this._proc = Gio.Subprocess.new(
                ['udevadm', 'monitor', '--udev',
                 '--subsystem-match=usb', '--subsystem-match=input'],
                Gio.SubprocessFlags.STDOUT_PIPE | Gio.SubprocessFlags.STDERR_SILENCE);
            this._stream = new Gio.DataInputStream({
                base_stream: this._proc.get_stdout_pipe(),
                close_base_stream: true,
            });
            this._readNext();
        } catch (_e) {
            this._scheduleRestart();
        }
    }

    _stopMonitor() {
        if (this._stream) {
            try { this._stream.close(null); } catch (_e) {}
            this._stream = null;
        }
        if (this._proc) {
            try { this._proc.force_exit(); } catch (_e) {}
            this._proc = null;
        }
    }

    _scheduleRestart() {
        if (!this._active || this._restartId)
            return;
        this._restartId = GLib.timeout_add(GLib.PRIORITY_DEFAULT, 3000, () => {
            this._restartId = 0;
            if (this._active) {
                this._stopMonitor();
                this._startMonitor();
            }
            return GLib.SOURCE_REMOVE;
        });
    }

    _readNext() {
        if (!this._active || !this._stream)
            return;
        try {
            this._stream.read_line_async(GLib.PRIORITY_DEFAULT, null, (stream, res) => {
                if (!this._active)
                    return;
                try {
                    const [line] = stream.read_line_finish(res);
                    if (line === null || line === undefined) {
                        this._scheduleRestart();
                        return;
                    }
                    this._handleLine(typeof line === 'string' ? line : new TextDecoder().decode(line));
                    this._readNext();
                } catch (_e) {
                    if (this._active)
                        this._scheduleRestart();
                }
            });
        } catch (_e) {
            this._scheduleRestart();
        }
    }

    _handleLine(line) {
        if (!this._settings.enabled)
            return;
        const tokens = line.trim().split(/\s+/);
        let action = null;
        let devpath = null;
        for (let i = 0; i < tokens.length - 1; i++) {
            if (tokens[i] === 'add' || tokens[i] === 'remove') {
                if (tokens[i + 1].startsWith('/')) {
                    action = tokens[i];
                    devpath = tokens[i + 1];
                    break;
                }
            }
        }
        if (!action || !devpath)
            return;

        const base = devpath.split('/').pop();
        // Input subsystem: only input/inputN nodes (never input/eventN or input/mice).
        const isInputNode = /\/input\/input\d+$/.test(devpath);
        // Physical USB device or USB interface node (skip root hubs usb1, usb2...).
        const usbMatch = devpath.match(/\/(\d+-\d+(?:\.\d+)*)(:\d+\.\d+)?$/);
        if (!isInputNode && !usbMatch)
            return;

        let groupKey;
        const usbTokens = devpath.split('/').filter(s => /^\d+-\d+(?:\.\d+)*(:\d+\.\d+)?$/.test(s));
        if (usbTokens.length > 0) {
            // Group all interfaces of one physical USB device under its USB port node.
            groupKey = 'usb:' + usbTokens[usbTokens.length - 1].split(':')[0];
        } else if (isInputNode) {
            // Non-USB-bus HID input, e.g. uhid virtual mouse/keyboard.
            const isUsbLike = devpath.includes('/uhid') || devpath.includes('/hid');
            if (!isUsbLike)
                return;
            groupKey = 'in:' + devpath.replace(/\/input\/input\d+$/, '');
        } else {
            groupKey = 'usb:' + usbMatch[1];
        }

        const map = action === 'add' ? this._addGroups : this._remGroups;
        if (!map.has(groupKey))
            map.set(groupKey, new Set());
        map.get(groupKey).add(devpath);

        if (!this._flushId) {
            this._flushId = GLib.timeout_add(GLib.PRIORITY_DEFAULT, DEBOUNCE_MS, () => {
                this._flushId = 0;
                if (this._active)
                    this._flush();
                return GLib.SOURCE_REMOVE;
            });
        }
    }

    _flush() {
        this._loadConfig();
        const adds = [...this._addGroups.entries()];
        const rems = [...this._remGroups.entries()];
        this._addGroups.clear();
        this._remGroups.clear();

        if (!this._settings.enabled)
            return;

        const now = GLib.get_monotonic_time();
        const notifyInsert = this._settings.notifyInsert !== undefined
            ? this._settings.notifyInsert : true;
        for (const [key, paths] of adds) {
            const last = this._lastAddUs.get(key) || 0;
            if (now - last < SAME_DEVICE_COOLDOWN_US)
                continue;
            if (!this._isPhysicallyPresent(key, paths)) {
                console.log(`[elish-usb-notify] insert skipped (device already absent in sysfs) key=${key}`);
                continue;
            }
            try {
                const info = this._describeGroup(key, [...paths]);
                if (!info || info.isHub)
                    continue;
                this._lastAddUs.set(key, now);
                this._groupInfo.set(key, {info, ts: now});
                if (notifyInsert) {
                    this._notify(info.title, info.body, 'add', key, info);
                } else {
                    console.log(`[elish-usb-notify] insert suppressed by settings key=${key}`);
                }
            } catch (_e) {
                // Never let a single device event disturb the shell.
            }
        }

        if (!this._settings.notifyRemove && !this._settings.notifyDisconnect)
            return;
        for (const [key, paths] of rems) {
            const lastRem = this._lastRemoveUs.get(key) || 0;
            if (now - lastRem < REMOVE_COOLDOWN_US)
                continue;
            // USB interface/input remove nodes also fire on driver unbind/rebind.
            // Only toast when the physical USB port node is truly gone from sysfs.
            if (this._isPhysicallyPresent(key, paths)) {
                console.log(`[elish-usb-notify] remove skipped (physical device still in sysfs) key=${key}`);
                continue;
            }
            try {
                let info = null;
                const cached = this._groupInfo.get(key);
                if (cached && now - cached.ts < INFO_CACHE_TTL_US) {
                    info = cached.info;
                } else {
                    // Look up residual info (input remove often still has cache; fallback generic).
                    const p = [...paths][0];
                    info = this._classifyInfo({}, readSmallFile('/sys' + p + '/name'), {}, key);
                }
                this._lastRemoveUs.set(key, now);
                const body = info && info.shortName ? info.shortName : key.replace(/^(usb|in):/, '');
                this._notify('USB 设备已断开', `${body} 已拔出`, 'remove', key, {kind: 'remove'});
            } catch (_e) {
                // Ignore removal errors.
            }
        }
    }

    _isPhysicallyPresent(key, paths) {
        if (key.startsWith('usb:')) {
            const usbAddr = key.slice(4);
            return GLib.file_test(`/sys/bus/usb/devices/${usbAddr}`, GLib.FileTest.EXISTS);
        }
        return [...paths].some(p => GLib.file_test('/sys' + p, GLib.FileTest.EXISTS));
    }

    _describeGroup(key, devpaths) {
        const mergedProps = {};
        let usbProduct = '';
        let usbVendor = '';
        let vid = '';
        let pid = '';
        let bDeviceClass = '';
        let inputName = '';

        // Sort so shorter (parent USB node) paths come first for sysfs identity,
        // and interface/input nodes add their specific capabilities.
        const sorted = devpaths.slice().sort((a, b) => a.length - b.length);
        for (const dp of sorted.slice(0, 10)) {
            const syspath = '/sys' + dp;
            const props = queryUdevProps(syspath);
            for (const [k, v] of Object.entries(props)) {
                if (!(k in mergedProps) || mergedProps[k] === '')
                    mergedProps[k] = v;
            }
            const base = dp.split('/').pop();
            if (/^input\d+$/.test(base) && !inputName)
                inputName = readSmallFile(syspath + '/name');
            const usbNodeMatch = dp.match(/\/(\d+-\d+(?:\.\d+)*)(:\d+\.\d+)?$/);
            if (usbNodeMatch && !bDeviceClass) {
                const usbSys = '/sys/bus/usb/devices/' + usbNodeMatch[1];
                usbProduct = readSmallFile(usbSys + '/product') || usbProduct;
                usbVendor = readSmallFile(usbSys + '/manufacturer') || usbVendor;
                vid = fmtHex(readSmallFile(usbSys + '/idVendor')) || vid;
                pid = fmtHex(readSmallFile(usbSys + '/idProduct')) || pid;
                bDeviceClass = readSmallFile(usbSys + '/bDeviceClass') || bDeviceClass;
            }
            if (!vid && props.ID_VENDOR_ID)
                vid = fmtHex(props.ID_VENDOR_ID);
            if (!pid && props.ID_MODEL_ID)
                pid = fmtHex(props.ID_MODEL_ID);
        }

        // Fallback VID:PID from input sysfs id/vendor and id/product.
        if ((!vid || !pid) && key.startsWith('in:')) {
            const inDir = '/sys' + devpaths[0];
            vid = vid || fmtHex(readSmallFile(inDir + '/id/vendor'));
            pid = pid || fmtHex(readSmallFile(inDir + '/id/product'));
        }

        const isHub = (bDeviceClass === '09' || bDeviceClass === '0x09') && !inputName &&
            mergedProps.ID_INPUT_MOUSE !== '1' && mergedProps.ID_INPUT_KEYBOARD !== '1' &&
            !mergedProps.ID_FS_TYPE;

        // Ignore root hub pseudo-devices (sysname usb1/usb2 with vendor Linux).
        if (/^usb:\d+$/.test(key) || (usbVendor === 'Linux' && usbProduct.includes('Host Controller')))
            return null;

        return this._classifyInfo(mergedProps, inputName, {usbProduct, usbVendor, vid, pid}, key, isHub);
    }

    _classifyInfo(props, inputName, extra, key, isHub = false) {
        const product = extra.usbProduct || inputName ||
            props.ID_MODEL_FROM_DATABASE || props.ID_MODEL || props.ID_PRODUCT ||
            props.ID_DEVICE_NAME || '';
        const vendor = extra.usbVendor || props.ID_VENDOR_FROM_DATABASE || props.ID_VENDOR || '';
        const vid = extra.vid || fmtHex(props.ID_VENDOR_ID) || '';
        const pid = extra.pid || fmtHex(props.ID_MODEL_ID) || '';
        const modelLower = (product + ' ' + (props.ID_USB_CLASS_FROM_DATABASE || '')).toLowerCase();

        // Skip hub-only groups.
        const classDb = (props.ID_USB_CLASS_FROM_DATABASE || '').toLowerCase();
        const realHub = isHub || (classDb.includes('hub') && props.ID_INPUT_MOUSE !== '1' &&
            props.ID_INPUT_KEYBOARD !== '1' && !props.ID_FS_TYPE);

        let kind = 'other';
        let iconName = 'drive-removable-media-usb-symbolic';
        let title = 'USB 设备已连接';

        const isMouse = props.ID_INPUT_MOUSE === '1' || (props.ID_INPUT_POINTER === '1' && props.ID_INPUT_KEYBOARD !== '1') || modelLower.includes('mouse');
        const isKeyboard = props.ID_INPUT_KEYBOARD === '1' || modelLower.includes('keyboard') || modelLower.includes('kbd');
        const isStorage = !!props.ID_FS_TYPE || classDb.includes('mass storage') || (props.ID_USB_CLASS_FROM_DATABASE || '').toLowerCase().includes('storage');
        const isCamera = !!props.ID_V4L_PRODUCT || classDb.includes('video');
        const isNet = (props.ID_USB_DRIVER || '') === 'cdc_ether' || (props.ID_USB_DRIVER || '') === 'rndis_host' ||
            classDb.includes('comm') || modelLower.includes('ethernet') || modelLower.includes('network') || modelLower.includes('rndis');
        const isFingerprint = modelLower.includes('fingerprint') || modelLower.includes('goodix') || modelLower.includes('synaptics fp');

        if (isMouse && !isKeyboard) {
            kind = 'mouse'; iconName = 'input-mouse-symbolic'; title = '鼠标已连接';
        } else if (isKeyboard) {
            kind = 'keyboard'; iconName = 'input-keyboard-symbolic'; title = '键盘已连接';
        } else if (isStorage) {
            kind = 'storage'; iconName = 'drive-removable-media-symbolic'; title = 'U盘 / USB 存储已连接';
        } else if (isCamera) {
            kind = 'camera'; iconName = 'camera-web-symbolic'; title = 'USB 摄像头已连接';
        } else if (isFingerprint) {
            kind = 'fingerprint'; iconName = 'dialog-password-symbolic'; title = 'USB 指纹设备已连接';
        } else if (isNet) {
            kind = 'net'; iconName = 'network-wired-symbolic'; title = 'USB 网卡已连接';
        }

        let shortName = product || key.replace(/^(usb|in):/, '');
        if (vendor && product && !product.toLowerCase().includes(vendor.toLowerCase()))
            shortName = `${vendor} ${product}`;
        const vidpid = vid && pid ? `${vid}:${pid}` : (props.HID_ID || '').split(':').slice(1).join(':').toLowerCase() || '未知';
        const body = `${shortName}\nVID:PID：${vidpid}`;

        return {kind, iconName, title, body, shortName, product, vendor, vid, pid, vidpid, isHub: realHub};
    }

    _notify(title, body, action, key, info) {
        try {
            Main.notify(title, body);
        } catch (_e) {
            // Fallback to direct D-Bus notification if Main.notify ever changes.
            try {
                this._bus && this._bus.call_sync('org.freedesktop.Notifications',
                    '/org/freedesktop/Notifications', 'org.freedesktop.Notifications',
                    'Notify', new GLib.Variant('(susssava{sv}i)', [
                        'elish-usb-notify', 0, info.iconName || 'usb-symbolic', title, body, [], {}, 4000,
                    ]), null, Gio.DBusCallFlags.NONE, -1, null);
            } catch (_e2) {}
        }

        console.log(`[elish-usb-notify] toast action=${action} kind=${info.kind || 'unknown'} key=${key} title=${title} vidpid=${info.vidpid || ''}`);

        // Structured session-bus signal for monitoring / test harnesses (not a toast).
        try {
            if (this._bus) {
                const payload = JSON.stringify({
                    action, key, title, body,
                    kind: info.kind || 'unknown',
                    product: info.product || '',
                    vendor: info.vendor || '',
                    vidpid: info.vidpid || '',
                    time: new Date().toISOString(),
                });
                this._bus.emit_signal(null, '/org/elish/UsbNotify', 'org.elish.UsbNotify',
                    'Notified', new GLib.Variant('(sssss)', [
                        action, info.kind || 'unknown', title, body, payload,
                    ]));
            }
        } catch (_e) {
            // Bus signal is best-effort only.
        }
    }
}
