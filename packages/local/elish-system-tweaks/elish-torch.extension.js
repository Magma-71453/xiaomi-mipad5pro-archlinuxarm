import Clutter from 'gi://Clutter';
import Gio from 'gi://Gio';
import GLib from 'gi://GLib';
import GObject from 'gi://GObject';
import St from 'gi://St';

import * as Main from 'resource:///org/gnome/shell/ui/main.js';
import * as PopupMenu from 'resource:///org/gnome/shell/ui/popupMenu.js';
import {Slider} from 'resource:///org/gnome/shell/ui/slider.js';
import {Extension} from 'resource:///org/gnome/shell/extensions/extension.js';
import {QuickMenuToggle, SystemIndicator} from 'resource:///org/gnome/shell/ui/quickSettings.js';

const HELPER = '/usr/local/bin/elish-torch';
const SUDO = '/usr/bin/sudo';
const STATUS_JSON = `${GLib.get_user_runtime_dir()}/elish-torch-status.json`;
const FASTCHARGE_STATUS_JSON = `${GLib.get_user_runtime_dir()}/elish-fastcharge-status.json`;
const WIFI_DEDUP_STATUS_JSON = `${GLib.get_user_runtime_dir()}/elish-wifi-dedup-status.json`;
const COMBINED_STATUS_JSON = `${GLib.get_user_runtime_dir()}/elish-ext-status.json`;

function writeJson(path, obj) {
    try {
        GLib.file_set_contents(path, JSON.stringify(obj, null, 2) + '\n');
    } catch (e) {
        logError(e, 'elish-torch: write status json');
    }
}

function readJson(path) {
    try {
        if (!GLib.file_test(path, GLib.FileTest.EXISTS))
            return null;
        const [ok, contents] = GLib.file_get_contents(path);
        if (!ok)
            return null;
        return JSON.parse(new TextDecoder().decode(contents).trim());
    } catch (_e) {
        return null;
    }
}

// Unique GType names allow live module reloads in the same gnome-shell process.
const TorchToggle = GObject.registerClass({
    GTypeName: `ElishTorchToggle${GLib.get_monotonic_time().toString(16)}`,
},
class TorchToggle extends QuickMenuToggle {
    _init(extensionPath) {
        super._init({
            title: '手电筒',
            menuEnabled: true,
            menuButtonAccessibleName: '调整手电筒亮度',
        });

        this._extensionPath = extensionPath;
        this._iconOnPath = `${extensionPath}/icons/torch-on-symbolic.svg`;
        this._iconOffPath = `${extensionPath}/icons/torch-off-symbolic.svg`;
        this._torchOn = false;
        this._brightness = 30;
        this._raw = 0;
        this._maxRaw = 255;
        this._updatingSlider = false;
        this._sliderTimer = 0;
        this._destroyed = false;
        this._lastError = '';
        this._queue = Promise.resolve();

        this._sliderItem = new PopupMenu.PopupBaseMenuItem({
            reactive: true,
            activate: false,
            can_focus: false,
        });
        const box = new St.BoxLayout({
            orientation: Clutter.Orientation.VERTICAL,
            x_expand: true,
            style: 'padding: 6px 12px;',
        });
        const header = new St.BoxLayout({x_expand: true});
        const titleLabel = new St.Label({
            text: '手电筒亮度',
            x_expand: true,
            y_align: Clutter.ActorAlign.CENTER,
        });
        this._sliderLabel = new St.Label({text: '30%'});
        header.add_child(titleLabel);
        header.add_child(this._sliderLabel);

        this._slider = new Slider(0.3);
        box.add_child(header);
        box.add_child(this._slider);
        this._sliderItem.add_child(box);
        this.menu.addMenuItem(this._sliderItem);

        this._sliderId = this._slider.connect('notify::value', () => {
            const pct = Math.round(this._slider.value * 100);
            this._sliderLabel.text = `${pct}%`;
            if (this._updatingSlider)
                return;
            if (this._sliderTimer)
                GLib.source_remove(this._sliderTimer);
            this._sliderTimer = GLib.timeout_add(GLib.PRIORITY_DEFAULT, 180, () => {
                this._sliderTimer = 0;
                this._runCli(['brightness', String(pct)]);
                return GLib.SOURCE_REMOVE;
            });
        });

        this._dragEndId = this._slider.connect('drag-end', () => {
            const pct = Math.round(this._slider.value * 100);
            if (this._sliderTimer) {
                GLib.source_remove(this._sliderTimer);
                this._sliderTimer = 0;
            }
            this._runCli(['brightness', String(pct)]);
        });

        this._clickedId = this.connect('clicked', () => {
            this._runCli(this._torchOn ? ['off'] : ['on']);
        });

        this._menuOpenId = this.menu.connect('open-state-changed', (_m, isOpen) => {
            if (isOpen)
                this._runCli(['status']);
        });

        this._applyState({
            on: false,
            brightness: this._brightness,
            raw: 0,
            max_brightness: 255,
        });
    }

    _applyState(state) {
        this._torchOn = !!state.on;
        this._brightness = Number.isFinite(state.brightness) ? state.brightness : this._brightness;
        this._raw = state.raw ?? 0;
        this._maxRaw = state.max_brightness ?? 255;

        this.checked = this._torchOn;
        this.subtitle = this._torchOn ? `${this._brightness}%` : '已关闭';
        this.gicon = new Gio.FileIcon({
            file: Gio.File.new_for_path(this._torchOn ? this._iconOnPath : this._iconOffPath),
        });

        this._updatingSlider = true;
        this._slider.value = Math.max(0, Math.min(1, this._brightness / 100));
        this._updatingSlider = false;
        this._sliderLabel.text = `${this._brightness}%`;
        this._writeStatus();
    }

    _writeStatus(extra = {}) {
        writeJson(STATUS_JSON, {
            extension: 'elish-torch@elish',
            toggleExists: true,
            toggleInQuickSettings: true,
            toggleVisible: this.visible,
            checked: this.checked,
            on: this._torchOn,
            title: this.title,
            subtitle: this.subtitle,
            iconPath: this._torchOn ? this._iconOnPath : this._iconOffPath,
            sliderExists: !!this._slider,
            sliderInMenu: !!this._sliderItem?.get_parent(),
            sliderValuePct: Math.round((this._slider?.value ?? 0) * 100),
            brightnessPct: this._brightness,
            raw: this._raw,
            maxRaw: this._maxRaw,
            lastError: this._lastError,
            timestamp: new Date().toISOString(),
            ...extra,
        });
        this._writeCombinedStatus(extra);
    }

    _writeCombinedStatus(extra = {}) {
        const fc = readJson(FASTCHARGE_STATUS_JSON) ?? {};
        const wifi = readJson(WIFI_DEDUP_STATUS_JSON) ?? {};
        const visibleWifi = Array.isArray(wifi.visibleMenuItemIfaces)
            ? wifi.visibleMenuItemIfaces
            : (Array.isArray(wifi.menuItemIfaces) ? wifi.menuItemIfaces : []);
        const torchExists = extra.toggleExists ?? true;
        writeJson(COMBINED_STATUS_JSON, {
            torch_on: torchExists ? this._torchOn : false,
            torch_slider_exists: torchExists ? !!(this._slider && this._sliderItem?.get_parent()) : false,
            torch_level: this._brightness,
            torch_raw: this._raw,
            fastcharge_badge_visible: !!fc.badgeVisible,
            visible_wifi_ifaces: visibleWifi,
            wifi_dedup_hooked: !!wifi.hooked,
            fastcharge_badge_created: !!fc.badgeCreated,
            timestamp: new Date().toISOString(),
        });
    }

    _runCli(args) {
        const execOne = async () => {
            if (this._destroyed)
                return;
            try {
                const proc = new Gio.Subprocess({
                    argv: [SUDO, '-n', HELPER, ...args],
                    flags: Gio.SubprocessFlags.STDOUT_PIPE | Gio.SubprocessFlags.STDERR_PIPE,
                });
                proc.init(null);
                const [, outBuf, errBuf] = proc.communicate_utf8(null, null);
                const stdout = outBuf instanceof Uint8Array ? new TextDecoder().decode(outBuf) : String(outBuf ?? '');
                const stderr = errBuf instanceof Uint8Array ? new TextDecoder().decode(errBuf) : String(errBuf ?? '');
                if (!proc.get_successful()) {
                    this._lastError = `rc!=0: ${stderr || stdout}`;
                    this._writeStatus();
                    return;
                }
                const state = JSON.parse(stdout.trim());
                this._lastError = '';
                this._applyState(state);
            } catch (e) {
                this._lastError = `${e}`;
                this._writeStatus();
                logError(e, 'elish-torch: run elish-torch failed');
            }
        };
        this._queue = this._queue.then(execOne, execOne);
    }

    refreshStatus() {
        this._runCli(['status']);
    }

    checkTestRequest() {
        const reqPath = `${GLib.get_user_runtime_dir()}/elish-torch-run-request.json`;
        try {
            if (!GLib.file_test(reqPath, GLib.FileTest.EXISTS))
                return;
            const [, bytes] = GLib.file_get_contents(reqPath);
            try {
                GLib.unlink(reqPath);
            } catch (_e) {}
            const req = JSON.parse(new TextDecoder().decode(bytes).trim());
            if (req.click === true)
                this.emit('clicked');
            if (typeof req.sliderPct === 'number' && Number.isFinite(req.sliderPct))
                this._slider.value = Math.max(0, Math.min(1, req.sliderPct / 100));
            if (Array.isArray(req.args) && req.args.every(a => typeof a === 'string'))
                this._runCli(req.args);
        } catch (e) {
            this._lastError = `testRequest: ${e}`;
        }
    }

    destroy() {
        this._destroyed = true;
        if (this._sliderTimer) {
            GLib.source_remove(this._sliderTimer);
            this._sliderTimer = 0;
        }
        if (this._sliderId) {
            this._slider.disconnect(this._sliderId);
            this._sliderId = 0;
        }
        if (this._dragEndId) {
            this._slider.disconnect(this._dragEndId);
            this._dragEndId = 0;
        }
        if (this._clickedId) {
            this.disconnect(this._clickedId);
            this._clickedId = 0;
        }
        if (this._menuOpenId) {
            this.menu.disconnect(this._menuOpenId);
            this._menuOpenId = 0;
        }
        this._writeStatus({toggleExists: false, toggleInQuickSettings: false, toggleVisible: false});
        super.destroy();
    }
});

const Indicator = GObject.registerClass({
    GTypeName: `ElishTorchIndicator${GLib.get_monotonic_time().toString(16)}`,
},
class Indicator extends SystemIndicator {
    _init(extensionPath) {
        super._init();
        this.toggle = new TorchToggle(extensionPath);
        this.quickSettingsItems.push(this.toggle);
    }

    destroy() {
        for (const item of this.quickSettingsItems)
            item.destroy();
        this.quickSettingsItems = [];
        super.destroy();
    }
});

export default class TorchExtension extends Extension {
    enable() {
        this._indicator = new Indicator(this.path);
        Main.panel.statusArea.quickSettings.addExternalIndicator(this._indicator);
        this.toggle = this._indicator.toggle;
        this.toggle.refreshStatus();

        // Refresh CLI state only on a slow cadence; status JSON is written from
        // cached in-memory state every 2s without spawning sudo.
        this._statusTimer = GLib.timeout_add_seconds(GLib.PRIORITY_DEFAULT, 10, () => {
            this.toggle?.refreshStatus();
            return GLib.SOURCE_CONTINUE;
        });
        this._jsonTimer = GLib.timeout_add_seconds(GLib.PRIORITY_DEFAULT, 2, () => {
            this.toggle?.checkTestRequest?.();
            this.toggle?._writeStatus();
            return GLib.SOURCE_CONTINUE;
        });
    }

    disable() {
        if (this._statusTimer) {
            GLib.source_remove(this._statusTimer);
            this._statusTimer = 0;
        }
        if (this._jsonTimer) {
            GLib.source_remove(this._jsonTimer);
            this._jsonTimer = 0;
        }
        this._indicator?.destroy();
        this._indicator = null;
        this.toggle = null;
    }
}
