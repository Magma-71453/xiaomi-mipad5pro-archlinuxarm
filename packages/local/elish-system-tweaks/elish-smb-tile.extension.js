// elish-smb-tile@elish — SMB file sharing Quick Settings tile for GNOME Shell 51.
// Uses the same QuickMenuToggle + SystemIndicator pattern as elish-torch@elish.
// Toggle action: sudo -n /usr/local/bin/elish-smb start|stop
// State sync: /usr/local/bin/elish-smb status every 3s + immediately after toggle.

import Gio from 'gi://Gio';
import GLib from 'gi://GLib';
import GObject from 'gi://GObject';

import * as Main from 'resource:///org/gnome/shell/ui/main.js';
import {Extension} from 'resource:///org/gnome/shell/extensions/extension.js';
import {QuickMenuToggle, SystemIndicator} from 'resource:///org/gnome/shell/ui/quickSettings.js';

const HELPER = '/usr/local/bin/elish-smb';
const SUDO = '/usr/bin/sudo';
const STATUS_JSON = `${GLib.get_user_runtime_dir()}/elish-smb-tile-status.json`;

function writeJson(path, obj) {
    try {
        GLib.file_set_contents(path, JSON.stringify(obj, null, 2) + '\n');
    } catch (e) {
        logError(e, 'elish-smb-tile: write status json');
    }
}

function runArgv(argv) {
    return new Promise(resolve => {
        let proc;
        try {
            proc = Gio.Subprocess.new(
                argv,
                Gio.SubprocessFlags.STDOUT_PIPE | Gio.SubprocessFlags.STDERR_PIPE);
        } catch (e) {
            resolve({ok: false, stdout: '', stderr: `${e}`});
            return;
        }
        proc.communicate_utf8_async(null, null, (p, res) => {
            try {
                const [ok, stdout, stderr] = p.communicate_utf8_finish(res);
                resolve({ok: Boolean(ok) && p.get_successful(), stdout: stdout || '', stderr: stderr || ''});
            } catch (e) {
                resolve({ok: false, stdout: '', stderr: `${e}`});
            }
        });
    });
}

const SmbToggle = GObject.registerClass({
    GTypeName: `ElishSmbToggle${GLib.get_monotonic_time().toString(16)}`,
},
class SmbToggle extends QuickMenuToggle {
    _init() {
        super._init({
            title: 'SMB 共享',
            subtitle: '检查中…',
            gicon: Gio.ThemedIcon.new('network-server-symbolic'),
            menuEnabled: false,
        });

        this._active = false;
        this._busy = false;
        this._destroyed = false;
        this._lastAction = '';
        this._lastError = '';
        this._lastToggleAt = 0;

        this._clickedId = this.connect('clicked', () => {
            this.toggleSMB();
        });
        this._writeStatus();
    }

    _writeStatus(extra = {}) {
        if (this._destroyed)
            return;
        writeJson(STATUS_JSON, {
            extension: 'elish-smb-tile@elish',
            toggleExists: true,
            toggleInQuickSettings: !!this.get_parent(),
            toggleVisible: this.visible,
            title: this.title,
            subtitle: this.subtitle,
            checked: this.checked,
            active: this._active,
            busy: this._busy,
            lastAction: this._lastAction,
            lastError: this._lastError,
            lastToggleAt: this._lastToggleAt,
            timestamp: new Date().toISOString(),
            ...extra,
        });
    }

    async _queryActive() {
        const r = await runArgv([HELPER, 'status']);
        return r.ok || r.stdout.trim() === 'active';
    }

    async refresh() {
        if (this._destroyed || this._busy)
            return this._active;
        const active = await this._queryActive();
        if (!this._destroyed && !this._busy) {
            this._active = active;
            this.checked = active;
            this.subtitle = active ? '已开启' : '已关闭';
            this.accessible_name = `SMB 文件共享：${this.subtitle}`;
            this._writeStatus();
        }
        return this._active;
    }

    // Returns a Promise resolving to {before, after, ok, action, stderr}.
    async toggleSMB() {
        if (this._destroyed)
            return {before: this._active, after: this._active, ok: false, action: 'destroyed'};
        if (this._busy)
            return {before: this._active, after: this._active, ok: false, action: 'busy'};
        this._busy = true;
        const before = await this._queryActive();
        const target = before ? 'stop' : 'start';
        this._lastAction = target;
        this.subtitle = target === 'stop' ? '正在关闭…' : '正在开启…';
        // Keep checked tied to real service state, never optimistic-only.
        this.checked = before;
        this._writeStatus();

        const res = await runArgv([SUDO, '-n', HELPER, target]);
        // Give systemd a moment to settle, then read the authoritative status.
        await new Promise(r => GLib.timeout_add(GLib.PRIORITY_DEFAULT, 700, () => {
            r();
            return GLib.SOURCE_REMOVE;
        }));
        const after = await this._queryActive();
        this._busy = false;
        if (!this._destroyed) {
            this._active = after;
            this.checked = after;
            this.subtitle = after ? '已开启' : '已关闭';
            this._lastError = res.ok ? '' : (res.stderr || res.stdout).trim();
            this._lastToggleAt = Date.now();
            this._writeStatus();
        }
        return {before, after, ok: res.ok, action: target, stdout: res.stdout.trim(), stderr: res.stderr.trim()};
    }

    destroy() {
        this._destroyed = true;
        if (this._clickedId) {
            try { this.disconnect(this._clickedId); } catch (_e) {}
            this._clickedId = 0;
        }
        this._writeStatus({toggleExists: false});
        super.destroy();
    }
});

const Indicator = GObject.registerClass({
    GTypeName: `ElishSmbIndicator${GLib.get_monotonic_time().toString(16)}`,
},
class Indicator extends SystemIndicator {
    _init() {
        super._init();
        this.smbToggle = new SmbToggle();
        this.toggle = this.smbToggle;
        this.quickSettingsItems.push(this.smbToggle);
    }

    destroy() {
        for (const item of this.quickSettingsItems)
            item.destroy();
        this.quickSettingsItems = [];
        super.destroy();
    }
});

export default class SmbTileExtension extends Extension {
    enable() {
        this._indicator = new Indicator();
        Main.panel.statusArea.quickSettings.addExternalIndicator(this._indicator);
        this.toggle = this._indicator.smbToggle;
        this.toggle.refresh();

        this._syncTimer = GLib.timeout_add_seconds(GLib.PRIORITY_DEFAULT, 3, () => {
            this.toggle?.refresh();
            return GLib.SOURCE_CONTINUE;
        });
    }

    disable() {
        if (this._syncTimer) {
            GLib.source_remove(this._syncTimer);
            this._syncTimer = 0;
        }
        if (this._indicator) {
            this._indicator.get_parent()?.remove_child(this._indicator);
            this._indicator.destroy();
            this._indicator = null;
        }
        this.toggle = null;
        writeJson(STATUS_JSON, {
            extension: 'elish-smb-tile@elish',
            toggleExists: false,
            toggleVisible: false,
            timestamp: new Date().toISOString(),
        });
    }
}
