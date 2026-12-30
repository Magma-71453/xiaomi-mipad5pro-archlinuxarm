// elish-fastcharge@elish — GNOME Shell 51 top-bar charge / fast-charge indicator.
//
// Adds a QuickSettings.SystemIndicator to the top-right status area via
// quickSettings.addExternalIndicator(), so GNOME manages placement natively and
// the icon is always visible in the top bar (NOT only inside the menu).
//
// Three visually distinct states (shape + color):
//   idle   -> grey/white battery icon (no lightning)
//   normal -> bright green circle with a bold white lightning bolt
//   fast   -> orange/gold rounded badge with TWO white lightning bolts
// Hovering shows a short floating tooltip; no extra Quick Settings row is added.

import Clutter from 'gi://Clutter';
import Gio from 'gi://Gio';
import GLib from 'gi://GLib';
import GObject from 'gi://GObject';
import St from 'gi://St';

import * as Main from 'resource:///org/gnome/shell/ui/main.js';
import {SystemIndicator} from 'resource:///org/gnome/shell/ui/quickSettings.js';
import {Extension} from 'resource:///org/gnome/shell/extensions/extension.js';

const STATE_JSON = '/run/elish-charge-state.json';
const TEST_OVERRIDE_JSON = `${GLib.get_user_runtime_dir()}/elish-fastcharge-test.json`;
const STATUS_JSON = `${GLib.get_user_runtime_dir()}/elish-fastcharge-status.json`;
const ICONS = {
    idle: 'fastcharge-idle.svg',
    normal: 'fastcharge-normal.svg',
    fast: 'fastcharge-turbo.svg',
};

function readJson(path) {
    try {
        if (!path || !GLib.file_test(path, GLib.FileTest.EXISTS))
            return null;
        const [ok, contents] = GLib.file_get_contents(path);
        if (!ok)
            return null;
        return JSON.parse(new TextDecoder().decode(contents).trim());
    } catch (_e) {
        return null;
    }
}

function writeJson(path, obj) {
    try {
        GLib.file_set_contents(path, JSON.stringify(obj, null, 2) + '\n');
    } catch (e) {
        logError(e, 'elish-fastcharge: write status json');
    }
}

function readText(path) {
    try {
        if (!GLib.file_test(path, GLib.FileTest.EXISTS))
            return null;
        const [ok, contents] = GLib.file_get_contents(path);
        return ok ? new TextDecoder().decode(contents).trim() : null;
    } catch (_e) {
        return null;
    }
}

// Pure state -> presentation mapping (easy to unit-test with injected states).
export function resolveChargeView(state) {
    const s = state || {};
    const w = Number(s.watts ?? 0);
    const watts = Number.isFinite(w) && w >= 0 ? w : 0;
    const wattsText = `${watts.toFixed(1)} W`;

    // Short labels only: never reuse long exporter strings such as
    // "电源已连接（已充满） · 普通充电 X.X W". Menu row is omitted entirely;
    // the top-bar icon shows the three states and hover tooltip uses this text.
    const isFull = s.battery_status === 'Full' ||
        (s.plugged === true && s.mode_text === '已充满');
    if (s.fast_charging === true) {
        const modeText = '快充中';
        return {kind: 'fast', iconFile: ICONS.fast, modeText, tooltipText: modeText};
    }
    if (isFull) {
        const modeText = '已充满';
        return {kind: 'normal', iconFile: ICONS.normal, modeText, tooltipText: modeText};
    }
    if (s.charging === true) {
        const modeText = '充电中';
        return {kind: 'normal', iconFile: ICONS.normal, modeText, tooltipText: modeText};
    }
    const modeText = '未充电';
    return {kind: 'idle', iconFile: ICONS.idle, modeText, tooltipText: modeText};
}

const FastChargeIndicator = GObject.registerClass({
    GTypeName: `ElishFastChargeIndicator${GLib.get_monotonic_time().toString(16)}`,
},
class FastChargeIndicator extends SystemIndicator {
    _init(extensionPath) {
        super._init();
        this._extensionPath = extensionPath;
        this.reactive = true;
        this.set_name('elish-fast-charge-indicator');

        this._icon = this._addIndicator();
        this._icon.set_name('elish-fast-charge-topbar-icon');
        this._icon.icon_size = 22;
        this._icon.y_align = Clutter.ActorAlign.CENTER;
        this._icon.style = 'margin: 0 3px;';

        // Do NOT push any QuickSettings menu item: top-bar icon + tooltip only,
        // so the expanded panel stays compact without extra status rows.

        this._tooltip = null;
        this._currentView = null;

        this.connect('enter-event', () => {
            this._showTooltip();
            return Clutter.EVENT_PROPAGATE;
        });
        this.connect('leave-event', () => {
            this._hideTooltip();
            return Clutter.EVENT_PROPAGATE;
        });
        this.connect('notify::visible', () => {
            if (!this.visible)
                this._hideTooltip();
        });
    }

    updateState(state, source) {
        const view = resolveChargeView(state);
        this._currentView = view;
        const gicon = new Gio.FileIcon({
            file: Gio.File.new_for_path(`${this._extensionPath}/icons/${view.iconFile}`),
        });
        this._icon.gicon = gicon;
        this._icon.visible = true;
        this.visible = true; // SystemIndicator auto-syncs on child visible
        this._icon.accessible_name = view.modeText;
        if (this._tooltip && this._tooltip.visible)
            this._tooltip.text = view.tooltipText;

        let chain = [];
        let p = this.get_parent();
        while (p) {
            chain.push(`${p.constructor.name}:${p.get_name() || ''}`);
            p = p.get_parent();
        }

        writeJson(STATUS_JSON, {
            extension: 'elish-fastcharge@elish',
            badgeCreated: true,
            badgeVisible: this._icon.visible && this.visible,
            indicatorInTopBar: chain.some(s => s.startsWith('QuickSettings:')) && chain.some(s => s.startsWith('Panel:')),
            parentPath: 'quickSettings.addExternalIndicator -> quickSettings._indicators',
            parentChain: chain,
            iconSize: this._icon.icon_size,
            iconFile: view.iconFile,
            stateKey: view.kind,
            modeText: view.modeText,
            charging: !!state?.charging,
            fast_charging: !!state?.fast_charging,
            watts: Number(state?.watts ?? 0) || 0,
            source,
            testOverridePath: TEST_OVERRIDE_JSON,
            testOverrideActive: source === 'test-override',
            timestamp: new Date().toISOString(),
        });
        return view;
    }

    _showTooltip() {
        if (!this._currentView || !this.visible)
            return;
        if (!this._tooltip) {
            this._tooltip = new St.Label({
                style: 'background-color: rgba(24, 24, 27, 0.96); color: #ffffff; padding: 6px 10px; border-radius: 6px; font-size: 13px; border: 1px solid rgba(255,255,255,0.25);',
                reactive: false,
            });
        }
        this._tooltip.text = this._currentView.tooltipText;
        if (!this._tooltip.get_parent())
            Main.uiGroup.add_child(this._tooltip);
        const ext = this.get_transformed_extents();
        const ex = ext.get_x();
        const ey = ext.get_y();
        const ew = ext.get_width();
        const eh = ext.get_height();
        const tw = this._tooltip.get_width() || 220;
        const x = Math.max(4, Math.min(global.screen_width - tw - 8, Math.round(ex + ew / 2 - tw / 2)));
        const y = Math.round(ey + eh + 6);
        this._tooltip.set_position(x, y);
        this._tooltip.visible = true;
        if (this._tooltip.get_parent())
            this._tooltip.get_parent().set_child_above_sibling(this._tooltip, null);
    }

    _hideTooltip() {
        if (this._tooltip)
            this._tooltip.visible = false;
    }

    destroy() {
        this._hideTooltip();
        if (this._tooltip) {
            this._tooltip.get_parent()?.remove_child(this._tooltip);
            this._tooltip.destroy();
            this._tooltip = null;
        }
        for (const item of this.quickSettingsItems || []) {
            try {
                item.get_parent()?.remove_child(item);
                item.destroy();
            } catch (_e) {}
        }
        this.quickSettingsItems = [];
        super.destroy();
    }
});

export default class FastChargeExtension extends Extension {
    enable() {
        this._timer = 0;
        this._indicator = null;
        this._upowerProxy = null;
        try {
            this._upowerProxy = Gio.DBusProxy.new_sync(
                Gio.bus_get_sync(Gio.BusType.SYSTEM, null),
                Gio.DBusProxyFlags.NONE,
                null,
                'org.freedesktop.UPower',
                '/org/freedesktop/UPower/devices/DisplayDevice',
                'org.freedesktop.UPower.Device',
                null);
        } catch (_e) {
            this._upowerProxy = null;
        }

        this._attach();
        this._update();
        this._timer = GLib.timeout_add_seconds(GLib.PRIORITY_DEFAULT, 2, () => {
            if (!this._indicator || !this._indicator.get_parent())
                this._attach();
            this._update();
            return GLib.SOURCE_CONTINUE;
        });
    }

    _attach() {
        if (this._indicator && this._indicator.get_parent())
            return true;
        const qs = Main.panel.statusArea.quickSettings;
        if (!qs || typeof qs.addExternalIndicator !== 'function')
            return false;
        if (!this._indicator)
            this._indicator = new FastChargeIndicator(this.path);
        qs.addExternalIndicator(this._indicator);
        return true;
    }

    _fallbackState() {
        // UPower DisplayDevice D-Bus fallback.
        try {
            if (this._upowerProxy) {
                const stateVar = this._upowerProxy.get_cached_property('State');
                const rateVar = this._upowerProxy.get_cached_property('EnergyRate');
                const st = stateVar ? stateVar.unpack() : 0;
                const rate = rateVar ? Number(rateVar.unpack()) : 0;
                if (st === 1) {
                    return {charging: true, fast_charging: rate >= 25, watts: rate, _source: 'upower'};
                }
            }
        } catch (_e) {
            // Fall through to direct sysfs read.
        }
        const status = readText('/sys/class/power_supply/battery/status') || '';
        const vUv = parseInt(readText('/sys/class/power_supply/battery/voltage_now') || '0', 10) || 0;
        const iUa = Math.abs(parseInt(readText('/sys/class/power_supply/battery/current_now') || '0', 10) || 0);
        const watts = (vUv * iUa) / 1e12;
        return {charging: status === 'Charging', fast_charging: false, watts, _source: 'sysfs'};
    }

    _update() {
        if (!this._indicator)
            return;
        let state = readJson(TEST_OVERRIDE_JSON);
        let source = 'test-override';
        if (!state || typeof state !== 'object') {
            state = readJson(STATE_JSON);
            source = 'root-exporter';
        }
        if (!state || typeof state !== 'object' || typeof state.charging !== 'boolean') {
            state = this._fallbackState();
            source = state._source || 'fallback';
        }
        this._indicator.updateState(state, source);
    }

    disable() {
        if (this._timer) {
            GLib.source_remove(this._timer);
            this._timer = 0;
        }
        if (this._indicator) {
            for (const item of [...(this._indicator.quickSettingsItems || [])]) {
                try {
                    item.get_parent()?.remove_child(item);
                    item.destroy();
                } catch (_e) {}
            }
            this._indicator.quickSettingsItems = [];
            this._indicator.get_parent()?.remove_child(this._indicator);
            this._indicator.destroy();
            this._indicator = null;
        }
        this._upowerProxy = null;
        writeJson(STATUS_JSON, {
            extension: 'elish-fastcharge@elish',
            badgeCreated: false,
            badgeVisible: false,
            timestamp: new Date().toISOString(),
        });
    }
}
