// Quick Settings 60/120 Hz toggle for the Xiaomi Mi Pad 5 Pro (DSI-1).
//
// Clicking the tile runs `elish-refresh-rate toggle` with ELISH_RR_TEMPORARY=1
// (user-level gdctl over the session D-Bus, no root required). Temporary mode
// switches immediately without Mutter's 20-second persistent-config confirmation
// modal, so a single tap cleanly flips 60<->120 Hz. The label always shows the
// actual active refresh rate reported by Mutter and follows external changes
// through org.gnome.Mutter.DisplayConfig MonitorsChanged.

import Gio from 'gi://Gio';
import GLib from 'gi://GLib';
import GObject from 'gi://GObject';

import * as Main from 'resource:///org/gnome/shell/ui/main.js';
import {Extension} from 'resource:///org/gnome/shell/extensions/extension.js';
import {QuickToggle, SystemIndicator} from 'resource:///org/gnome/shell/ui/quickSettings.js';

const HELPER = '/usr/local/bin/elish-refresh-rate';
const BUS_NAME = 'org.gnome.Mutter.DisplayConfig';
const OBJ_PATH = '/org/gnome/Mutter/DisplayConfig';
const DBUS_IFACE = 'org.gnome.Mutter.DisplayConfig';

const RefreshToggle = GObject.registerClass({
    GTypeName: `ElishRefreshToggle${GLib.get_monotonic_time().toString(16)}`,
},
class RefreshToggle extends QuickToggle {
    _init() {
        super._init({
            title: '刷新率',
            iconName: 'display-symbolic',
        });

        this._destroyed = false;
        this._busy = false;
        this._refreshTimer = 0;
        this._subId = 0;
        this._rate = null;

        this.connect('clicked', () => this._toggleRate());
        this._subId = Gio.DBus.session.signal_subscribe(
            null, DBUS_IFACE, null, OBJ_PATH, null,
            Gio.DBusSignalFlags.NONE,
            () => this._scheduleRefresh());

        this._scheduleRefresh(0);
    }

    _scheduleRefresh(delayMs = 400) {
        if (this._destroyed)
            return;
        if (this._refreshTimer) {
            GLib.source_remove(this._refreshTimer);
            this._refreshTimer = 0;
        }
        this._refreshTimer = GLib.timeout_add(GLib.PRIORITY_DEFAULT, Math.max(delayMs, 1), () => {
            this._refreshTimer = 0;
            this._queryStatus();
            return GLib.SOURCE_REMOVE;
        });
    }

    _runHelper(args) {
        return new Promise(resolve => {
            let proc;
            try {
                proc = Gio.Subprocess.new(
                    ['/usr/bin/env', 'ELISH_RR_TEMPORARY=1', HELPER, ...args],
                    Gio.SubprocessFlags.STDOUT_PIPE | Gio.SubprocessFlags.STDERR_PIPE);
            } catch (e) {
                resolve({ok: false, stdout: '', stderr: `${e}`});
                return;
            }
            proc.communicate_utf8_async(null, null, (p, res) => {
                try {
                    const [commOk, stdout, stderr] = p.communicate_utf8_finish(res);
                    const ok = Boolean(commOk) && p.get_successful();
                    resolve({ok, stdout: stdout || '', stderr: stderr || ''});
                } catch (e) {
                    resolve({ok: false, stdout: '', stderr: `${e}`});
                }
            });
        });
    }

    _applyStatusText(text) {
        const m = (text || '').trim().match(/@([0-9]+(?:\.[0-9]+)?)/);
        if (!m)
            return;
        const rate = Math.round(parseFloat(m[1]));
        this._rate = rate;
        this.title = `${rate} Hz`;
        this.checked = rate >= 100;
        this.accessibleName = `刷新率 ${rate} Hz，点击切换 60/120 Hz`;
    }

    async _queryStatus() {
        if (this._destroyed || this._busy)
            return;
        const r = await this._runHelper(['status']);
        if (!this._destroyed && r.ok)
            this._applyStatusText(r.stdout);
    }

    async _toggleRate() {
        if (this._busy)
            return;
        this._busy = true;
        const prevRate = this._rate;
        try {
            // Ask helper to toggle; it blocks until Mutter confirms the new mode.
            const r = await this._runHelper(['toggle']);
            if (this._destroyed)
                return;
            if (r.ok) {
                this._applyStatusText(r.stdout);
            } else {
                const s = await this._runHelper(['status']);
                if (this._destroyed)
                    return;
                if (s.ok)
                    this._applyStatusText(s.stdout);
                logError(new Error(r.stderr || 'elish-refresh-rate failed'), 'elish-refresh-toggle');
            }
        } catch (e) {
            if (!this._destroyed && prevRate !== null)
                this._rate = prevRate;
            logError(e, 'elish-refresh-toggle');
        } finally {
            this._busy = false;
            this._scheduleRefresh(300);
        }
    }

    destroy() {
        this._destroyed = true;
        if (this._refreshTimer) {
            GLib.source_remove(this._refreshTimer);
            this._refreshTimer = 0;
        }
        if (this._subId) {
            Gio.DBus.session.signal_unsubscribe(this._subId);
            this._subId = 0;
        }
        super.destroy();
    }
});

const Indicator = GObject.registerClass({
    GTypeName: `ElishRefreshIndicator${GLib.get_monotonic_time().toString(16)}`,
},
class Indicator extends SystemIndicator {
    _init() {
        super._init();
        this._toggle = new RefreshToggle();
        this.quickSettingsItems.push(this._toggle);
    }

    destroy() {
        for (const item of this.quickSettingsItems)
            item.destroy();
        this.quickSettingsItems = [];
        super.destroy();
    }
});

export default class RefreshToggleExtension extends Extension {
    enable() {
        this._indicator = new Indicator();
        Main.panel.statusArea.quickSettings.addExternalIndicator(this._indicator);
        // Expose for automated inspection/testing (harmless read-only reference).
        this._indicator.refreshToggle = this._indicator._toggle;
    }

    disable() {
        this._indicator?.destroy();
        this._indicator = null;
    }
}
