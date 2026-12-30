import Gio from 'gi://Gio';
import GLib from 'gi://GLib';
import GObject from 'gi://GObject';

import * as Main from 'resource:///org/gnome/shell/ui/main.js';
import {Extension} from 'resource:///org/gnome/shell/extensions/extension.js';
import {QuickMenuToggle, SystemIndicator} from 'resource:///org/gnome/shell/ui/quickSettings.js';

const HELPER = '/usr/local/bin/elish-safe-airplane';
const SUDO = '/usr/bin/sudo';
const STATUS_JSON = `${GLib.get_user_runtime_dir()}/elish-airplane-safe.json`;
const NATIVE_JSON = `${GLib.get_user_runtime_dir()}/elish-native-airplane-filter.json`;

function writeJson(path, obj) {
    try {
        GLib.file_set_contents(path, JSON.stringify(obj, null, 2) + '\n');
    } catch (e) {
        logError(e, 'elish-airplane-safe: write status json');
    }
}

const AirplaneSafeToggle = GObject.registerClass(
{GTypeName: `ElishSafeAirplaneToggle${GLib.get_monotonic_time().toString(16)}`},
class AirplaneSafeToggle extends QuickMenuToggle {
    _init() {
        super._init({
            title: '飞行模式',
            gicon: Gio.ThemedIcon.new('airplane-mode-symbolic'),
            menuEnabled: false,
        });

        this._airplaneOn = false;
        this._busy = false;
        this._pendingAction = '';
        this._lastAction = '';
        this._lastError = '';
        this._destroyed = false;
        this._queue = Promise.resolve();
        this._lastState = null;

        this._clickedId = this.connect('clicked', () => {
            const target = this._airplaneOn ? 'off' : 'on';
            this._runAction(target);
        });

        this._writeStatus({toggleInQuickSettings: true});
    }

    _writeStatus(extra = {}) {
        if (this._destroyed)
            return;
        writeJson(STATUS_JSON, {
            extension: 'elish-airplane-safe@elish',
            toggleExists: true,
            toggleInQuickSettings: true,
            toggleVisible: this.visible,
            title: this.title,
            checked: this.checked,
            airplane: this._airplaneOn,
            busy: this._busy,
            pendingAction: this._pendingAction,
            lastAction: this._lastAction,
            lastError: this._lastError,
            state: this._lastState,
            timestamp: new Date().toISOString(),
            ...extra,
        });
    }

    _enqueue(fn) {
        this._queue = this._queue.then(fn, fn);
        return this._queue;
    }

    _exec(args) {
        return new Promise(resolve => {
            try {
                const proc = new Gio.Subprocess({
                    argv: [SUDO, '-n', HELPER, ...args],
                    flags: Gio.SubprocessFlags.STDOUT_PIPE | Gio.SubprocessFlags.STDERR_PIPE,
                });
                proc.init(null);
                proc.communicate_utf8_async(null, null, (source, res) => {
                    let stdout = '';
                    let stderr = '';
                    let ok = false;
                    try {
                        const r = source.communicate_utf8_finish(res);
                        ok = source.get_successful();
                        stdout = Array.isArray(r) ? (r[1] || '') : '';
                        stderr = Array.isArray(r) ? (r[2] || '') : '';
                    } catch (e) {
                        stderr = String(e);
                    }
                    let parsed = null;
                    if (stdout.trim()) {
                        try {
                            parsed = JSON.parse(stdout.trim());
                        } catch (_e) {}
                    }
                    resolve({ok, stdout, stderr, parsed});
                });
            } catch (e) {
                resolve({ok: false, stdout: '', stderr: String(e), parsed: null});
            }
        });
    }

    _applyParsed(parsed) {
        this._lastState = parsed;
        if (parsed && typeof parsed.airplane === 'boolean') {
            this._airplaneOn = parsed.airplane;
            this.checked = parsed.airplane;
        }
    }

    refreshStatus() {
        if (this._busy)
            return Promise.resolve();
        return this._enqueue(async () => {
            if (this._destroyed || this._busy)
                return;
            const r = await this._exec(['status']);
            if (this._destroyed || this._busy)
                return;
            if (r.ok && r.parsed) {
                this._lastError = '';
                this._applyParsed(r.parsed);
            } else {
                this._lastError = `status failed: ${r.stderr || r.stdout}`;
            }
            this._writeStatus();
        });
    }

    _runAction(action) {
        this._busy = true;
        this._pendingAction = action;
        this._lastError = '';
        this._writeStatus();
        this._enqueue(async () => {
            try {
                if (this._destroyed)
                    return;
                const r = await this._exec([action]);
                if (this._destroyed)
                    return;
                if (r.ok && r.parsed) {
                    this._lastAction = action;
                    this._applyParsed(r.parsed);
                } else {
                    this._lastError = `${action} failed: ${(r.stderr || r.stdout).trim()}`;
                    // Re-sync from actual status after failure.
                    const st = await this._exec(['status']);
                    if (!this._destroyed && st.ok && st.parsed)
                        this._applyParsed(st.parsed);
                }
                this._busy = false;
                this._pendingAction = '';
                this._writeStatus();
            } catch (e) {
                this._busy = false;
                this._pendingAction = '';
                this._lastError = String(e);
                this._writeStatus();
            }
        });
    }

    destroy() {
        this._destroyed = true;
        if (this._clickedId) {
            this.disconnect(this._clickedId);
            this._clickedId = 0;
        }
        writeJson(STATUS_JSON, {
            extension: 'elish-airplane-safe@elish',
            toggleExists: false,
            checked: false,
            airplane: false,
            timestamp: new Date().toISOString(),
        });
        super.destroy();
    }
});

const Indicator = GObject.registerClass(
{GTypeName: `ElishSafeAirplaneIndicator${GLib.get_monotonic_time().toString(16)}`},
class Indicator extends SystemIndicator {
    _init() {
        super._init();
        this.toggle = new AirplaneSafeToggle();
        this.quickSettingsItems.push(this.toggle);
    }

    destroy() {
        for (const item of [...this.quickSettingsItems]) {
            try {
                item.get_parent()?.remove_child(item);
                item.destroy();
            } catch (_e) {}
        }
        this.quickSettingsItems = [];
        if (this.get_parent())
            this.get_parent().remove_child(this);
        super.destroy();
    }
});

export default class AirplaneSafeExtension extends Extension {
    enable() {
        this._nativeItems = new Set();
        this._menuConns = [];
        this._nativeTimer = 0;
        this._filteringNative = false;

        this._indicator = new Indicator();
        Main.panel.statusArea.quickSettings.addExternalIndicator(this._indicator);
        this.toggle = this._indicator.toggle;
        this.toggle.refreshStatus();

        this._hookNativeHiding();
        this._applyNativeFilter();
        this._nativeTimer = GLib.timeout_add_seconds(GLib.PRIORITY_DEFAULT, 2, () => {
            this._applyNativeFilter();
            return GLib.SOURCE_CONTINUE;
        });

        this._pollTimer = GLib.timeout_add_seconds(GLib.PRIORITY_DEFAULT, 4, () => {
            this.toggle?.refreshStatus();
            return GLib.SOURCE_CONTINUE;
        });
    }

    _isNativeAirplaneItem(obj) {
        if (!obj || obj === this.toggle)
            return false;
        const cn = obj.constructor?.name || '';
        if (cn === 'AirplaneSafeToggle')
            return false;
        // Native GNOME 51 top-level toggle is RfkillToggle (writes rfkill!).
        return cn === 'RfkillToggle' || cn === 'AirplaneModeToggle';
    }

    _collectNativeItems() {
        const qs = Main.panel.statusArea.quickSettings;
        const found = new Set();
        for (const it of (qs._rfkill?.quickSettingsItems || [])) {
            if (this._isNativeAirplaneItem(it))
                found.add(it);
        }
        for (const it of (qs._network?.quickSettingsItems || [])) {
            if (this._isNativeAirplaneItem(it))
                found.add(it);
        }
        // Walk menu actor trees (main QS + network submenus) so recreated
        // items inside submenus are caught after every menu open.
        const roots = [
            qs.menu?.actor,
            qs._network?._wirelessToggle?.menu?.actor,
            qs._network?.menu?.actor,
        ].filter(Boolean);
        const seen = new Set();
        const visit = a => {
            if (!a || seen.has(a) || seen.size > 4000)
                return;
            seen.add(a);
            if (this._isNativeAirplaneItem(a))
                found.add(a);
            if (a.get_n_children) {
                for (let i = 0; i < a.get_n_children(); i++)
                    visit(a.get_child_at_index(i));
            }
        };
        for (const r of roots)
            visit(r);
        return found;
    }

    _hookNativeHiding() {
        const qs = Main.panel.statusArea.quickSettings;
        const connectMenu = m => {
            if (!m || this._menuConns.some(([obj]) => obj === m))
                return;
            try {
                const id = m.connect('open-state-changed', (_m, open) => {
                    if (open)
                        this._collapseOtherSubmenus();
                    this._applyNativeFilter();
                });
                this._menuConns.push([m, id]);
            } catch (_e) {}
        };
        connectMenu(qs.menu);
        connectMenu(qs._network?._wirelessToggle?.menu);
        connectMenu(qs._network?.menu);
    }

    _collapseOtherSubmenus() {
        const qs = Main.panel.statusArea.quickSettings;
        const toggles = [
            qs._network?._wirelessToggle,
            qs._powerProfiles?.quickSettingsItems?.[0],
            ...(qs._bluetooth?.quickSettingsItems || []),
        ].filter(Boolean);
        for (const t of toggles) {
            try {
                if (t.menu?.isOpen)
                    t.menu.close();
            } catch (_e) {}
        }
    }

    _applyNativeFilter() {
        const found = this._collectNativeItems();
        // Attach notify::visible guards once per item so GNOME re-showing it on
        // state changes immediately gets undone.
        for (const item of found) {
            if (!this._nativeItems.has(item)) {
                this._nativeItems.add(item);
                try {
                    const id = item.connect('notify::visible', () => {
                        if (!this._filteringNative && item.visible) {
                            this._filteringNative = true;
                            try {
                                item.visible = false;
                            } finally {
                                this._filteringNative = false;
                            }
                        }
                    });
                    item._elishAirplaneHideSignal = id;
                } catch (_e) {}
            }
        }
        this._filteringNative = true;
        try {
            for (const item of this._nativeItems) {
                try {
                    if (item.visible)
                        item.visible = false;
                } catch (_e) {}
            }
        } finally {
            this._filteringNative = false;
        }
        let visibleNative = 0;
        for (const item of this._nativeItems) {
            try {
                if (item.visible)
                    visibleNative++;
            } catch (_e) {}
        }
        writeJson(NATIVE_JSON, {
            extension: 'elish-airplane-safe@elish',
            trackedNativeItems: this._nativeItems.size,
            hiddenNativeCount: this._nativeItems.size - visibleNative,
            visibleNativeCount: visibleNative,
            safeToggleTitle: this.toggle?.title || null,
            safeToggleIcon: 'airplane-mode-symbolic',
            timestamp: new Date().toISOString(),
        });
    }

    disable() {
        if (this._pollTimer) {
            GLib.source_remove(this._pollTimer);
            this._pollTimer = 0;
        }
        if (this._nativeTimer) {
            GLib.source_remove(this._nativeTimer);
            this._nativeTimer = 0;
        }
        for (const [obj, id] of this._menuConns || []) {
            try {
                obj.disconnect(id);
            } catch (_e) {}
        }
        this._menuConns = [];
        for (const item of this._nativeItems || []) {
            try {
                if (item._elishAirplaneHideSignal) {
                    item.disconnect(item._elishAirplaneHideSignal);
                    delete item._elishAirplaneHideSignal;
                }
                // Restore GNOME default visibility when this extension is off.
                if (item.get_parent())
                    item.visible = true;
            } catch (_e) {}
        }
        this._nativeItems = new Set();
        this._indicator?.destroy();
        this._indicator = null;
        this.toggle = null;
        writeJson(NATIVE_JSON, {
            extension: 'elish-airplane-safe@elish',
            disabled: true,
            trackedNativeItems: 0,
            visibleNativeCount: -1,
            timestamp: new Date().toISOString(),
        });
    }
}
