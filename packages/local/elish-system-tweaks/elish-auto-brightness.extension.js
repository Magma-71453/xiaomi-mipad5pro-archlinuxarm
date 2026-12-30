// Compact "自动亮度" switch row placed directly below the native brightness
// slider in GNOME 51 Quick Settings. Bound bidirectionally to
// org.gnome.settings-daemon.plugins.power ambient-enabled.

import Atk from 'gi://Atk';
import Clutter from 'gi://Clutter';
import Gio from 'gi://Gio';
import St from 'gi://St';

import * as Main from 'resource:///org/gnome/shell/ui/main.js';
import {Extension} from 'resource:///org/gnome/shell/extensions/extension.js';
import {Switch} from 'resource:///org/gnome/shell/ui/popupMenu.js';

const POWER_SCHEMA = 'org.gnome.settings-daemon.plugins.power';
const KEY = 'ambient-enabled';
const DBUS_PATH = '/org/elish/AutoBrightness';
const DBUS_XML = `
<node>
  <interface name="org.elish.AutoBrightness">
    <method name="GetState">
      <arg type="s" direction="out" name="json"/>
    </method>
    <method name="ClickRow">
      <arg type="b" direction="out" name="ok"/>
    </method>
    <method name="SetEnabled">
      <arg type="b" direction="in" name="enabled"/>
      <arg type="b" direction="out" name="ok"/>
    </method>
    <method name="OpenPanel">
      <arg type="s" direction="out" name="result"/>
    </method>
    <method name="ClosePanel">
      <arg type="s" direction="out" name="result"/>
    </method>
  </interface>
</node>`;

export default class AutoBrightnessExtension extends Extension {
    enable() {
        this._settings = new Gio.Settings({schema_id: POWER_SCHEMA});
        this._row = null;
        this._brightnessItem = null;
        this._grid = null;
        this._qs = Main.panel.statusArea.quickSettings;
        this._grid = this._qs?.menu?._grid || null;

        this._buildRow();
        this._placeRow();

        // External changes (e.g. GNOME Settings -> Displays -> Automatic Brightness)
        // immediately update the switch visuals and pseudo-class.
        this._settingsId = this._settings.connect(`changed::${KEY}`, () => this._syncFromSettings());
        this._openStateId = this._qs.menu.connect('open-state-changed', (m, isOpen) => {
            if (isOpen) {
                this._placeRow();
                this._syncFromSettings();
            }
        });
        this._syncFromSettings();

        // Expose state/control on the Shell session-bus connection for automated
        // verification without enabling unsafe_mode / Eval.
        this._dbus = Gio.DBusExportedObject.wrapJSObject(DBUS_XML, this);
        this._dbus.export(Gio.DBus.session, DBUS_PATH);
    }

    disable() {
        if (this._dbus) {
            try {
                this._dbus.unexport();
            } catch (e) {
            }
            this._dbus = null;
        }
        if (this._settings && this._settingsId) {
            this._settings.disconnect(this._settingsId);
            this._settingsId = 0;
        }
        if (this._qs?.menu && this._openStateId) {
            try {
                this._qs.menu.disconnect(this._openStateId);
            } catch (e) {
            }
            this._openStateId = 0;
        }
        if (this._row) {
            try {
                if (this._row.get_parent())
                    this._row.get_parent().remove_child(this._row);
                this._row.destroy();
            } catch (e) {
            }
            this._row = null;
        }
        this._brightnessItem = null;
        this._grid = null;
        this._qs = null;
        this._settings = null;
    }

    _buildRow() {
        const initial = this._settings.get_boolean(KEY);
        const row = new St.Button({
            style_class: 'elish-auto-brightness-row button',
            reactive: true,
            can_focus: true,
            x_expand: true,
            y_expand: false,
            accessible_name: '自动亮度',
            accessible_role: Atk.Role.TOGGLE_BUTTON,
            style: 'padding: 4px 14px 4px 16px; border-radius: 22px; background-color: rgba(255, 255, 255, 0.06); min-height: 32px;',
        });

        const box = new St.BoxLayout({
            x_expand: true,
            y_align: Clutter.ActorAlign.CENTER,
            style: 'spacing: 10px;',
        });
        row.set_child(box);

        this._icon = new St.Icon({
            icon_name: 'display-brightness-symbolic',
            icon_size: 18,
            y_align: Clutter.ActorAlign.CENTER,
            style: 'color: rgba(255, 255, 255, 0.85);',
        });
        box.add_child(this._icon);

        this._label = new St.Label({
            text: '自动亮度',
            y_align: Clutter.ActorAlign.CENTER,
            x_expand: true,
            style: 'font-size: 14px; font-weight: 500; color: rgba(255, 255, 255, 0.95);',
        });
        box.add_child(this._label);

        this._statusLabel = new St.Label({
            text: initial ? '已开启' : '已关闭',
            y_align: Clutter.ActorAlign.CENTER,
            style: 'font-size: 12px; color: rgba(255, 255, 255, 0.65); margin-right: 4px;',
        });
        box.add_child(this._statusLabel);

        this._switch = new Switch(initial);
        // Clicks on the row (including the switch area) go through one path so
        // a single tap toggles once and never double-toggles.
        this._switch.reactive = false;
        box.add_child(this._switch);

        // Use St.Button::clicked (also triggered by touch/keyboard activation).
        this._clickedId = row.connect('clicked', () => this._toggleFromUi());
        this._row = row;
    }

    _findBrightnessItem() {
        const grid = this._qs?.menu?._grid;
        if (!grid)
            return null;
        const nativeItems = this._qs._brightness?.quickSettingsItems || [];
        for (const item of nativeItems) {
            if (item && item.get_parent() === grid)
                return item;
        }
        const n = grid.get_n_children();
        for (let i = 0; i < n; i++) {
            const c = grid.get_child_at_index(i);
            if (c?.iconName === 'display-brightness-symbolic' || c?.icon_name === 'display-brightness-symbolic')
                return c;
        }
        return null;
    }

    _placeRow() {
        const grid = this._qs?.menu?._grid;
        if (!grid || !this._row)
            return;
        this._grid = grid;
        const brightnessItem = this._findBrightnessItem();
        if (!brightnessItem)
            return;
        this._brightnessItem = brightnessItem;

        const lm = grid.layout_manager;
        const nCols = lm ? (lm.n_columns || lm.nColumns || 2) : 2;
        const colSpan = Math.min(nCols, 2);

        // Move only when not already immediately after the brightness slider.
        if (this._row.get_parent() === grid) {
            const bIdx = this._indexOf(grid, brightnessItem);
            const rIdx = this._indexOf(grid, this._row);
            if (bIdx >= 0 && rIdx === bIdx + 1)
                return;
        }

        // insertItemBefore(item, sibling, colSpan) puts item right before sibling.
        if (this._row.get_parent())
            this._row.get_parent().remove_child(this._row);
        const next = this._nextRealSibling(grid, brightnessItem);
        if (next)
            this._qs.menu.insertItemBefore(this._row, next, colSpan);
        else
            this._qs.menu.addItem(this._row, colSpan);
        this._row.show();
    }

    _indexOf(container, actor) {
        for (let i = 0; i < container.get_n_children(); i++) {
            if (container.get_child_at_index(i) === actor)
                return i;
        }
        return -1;
    }

    _nextRealSibling(grid, afterActor) {
        const idx = this._indexOf(grid, afterActor);
        if (idx < 0)
            return null;
        for (let i = idx + 1; i < grid.get_n_children(); i++) {
            const c = grid.get_child_at_index(i);
            if (c !== this._row)
                return c;
        }
        return null;
    }

    _syncFromSettings() {
        if (!this._settings || !this._switch)
            return;
        const enabled = this._settings.get_boolean(KEY);
        if (this._switch.state !== enabled)
            this._switch.state = enabled;
        this._statusLabel.text = enabled ? '已开启' : '已关闭';
        this._row.accessible_checked = enabled;
    }

    setAutoBrightness(enabled) {
        if (!this._settings)
            return false;
        const target = Boolean(enabled);
        if (this._settings.get_boolean(KEY) !== target) {
            this._settings.set_boolean(KEY, target);
            Gio.Settings.sync();
        }
        // Sync visuals immediately in addition to the changed:: signal.
        this._syncFromSettings();
        return true;
    }

    _toggleFromUi() {
        const cur = this._settings.get_boolean(KEY);
        return this.setAutoBrightness(!cur);
    }

    _rectOf(actor) {
        try {
            const ext = actor.get_transformed_extents();
            let x = 0, y = 0, w = actor.width, h = actor.height;
            if (typeof ext.get_x === 'function') {
                x = ext.get_x();
                y = ext.get_y();
                w = ext.get_width();
                h = ext.get_height();
            } else if (ext.origin && ext.size && typeof ext.origin === 'object') {
                x = ext.origin.x;
                y = ext.origin.y;
                w = ext.size.width;
                h = ext.size.height;
            } else {
                const pos = actor.get_transformed_position();
                if (Array.isArray(pos)) {
                    x = pos[0];
                    y = pos[1];
                }
            }
            return {
                x: Math.round(x),
                y: Math.round(y),
                w: Math.round(w),
                h: Math.round(h),
                rawW: Math.round(actor.width),
                rawH: Math.round(actor.height),
            };
        } catch (e) {
            return {x: -1, y: -1, w: 0, h: 0, rawW: 0, rawH: 0, err: `${e}`};
        }
    }

    GetState() {
        const b = this._brightnessItem || this._findBrightnessItem();
        const grid = this._grid;
        const bIdx = b && grid ? this._indexOf(grid, b) : -1;
        const rIdx = this._row && grid ? this._indexOf(grid, this._row) : -1;
        let colSpan = null;
        try {
            if (b && grid)
                colSpan = grid.layout_manager.get_child_meta(grid, b).columnSpan;
        } catch (e) {
        }
        return JSON.stringify({
            enabled: this._settings ? this._settings.get_boolean(KEY) : null,
            switchState: this._switch ? this._switch.state : null,
            switchPseudoChecked: this._switch ? this._switch.has_style_pseudo_class('checked') : null,
            switchReactive: this._switch ? this._switch.reactive : null,
            labelText: this._label ? this._label.text : null,
            statusText: this._statusLabel ? this._statusLabel.text : null,
            rowVisible: this._row ? this._row.visible : false,
            rowParentIsGrid: Boolean(this._row && grid && this._row.get_parent() === grid),
            brightnessIndex: bIdx,
            rowIndex: rIdx,
            immediatelyBelowBrightness: bIdx >= 0 && rIdx === bIdx + 1,
            brightnessColSpan: colSpan,
            rowColSpan: (() => {
                try {
                    return grid && this._row ? grid.layout_manager.get_child_meta(grid, this._row).columnSpan : null;
                } catch (e) {
                    return null;
                }
            })(),
            brightnessRect: b ? this._rectOf(b) : null,
            rowRect: this._row ? this._rectOf(this._row) : null,
            gridRect: grid ? this._rectOf(grid) : null,
            menuOpen: Boolean(this._qs?.menu?.isOpen),
            menuOpenAndMapped: Boolean(this._qs?.menu?.actor?.mapped),
            screenWidth: global.screen_width,
            screenHeight: global.screen_height,
            monitorScale: global.monitor_manager?.get_monitor_for_window?.(null) || 0,
            unsafeMode: global.context.unsafe_mode,
        });
    }

    ClickRow() {
        if (!this._row)
            return false;
        // Emit the exact signal a pointer/touch click emits on St.Button.
        this._row.emit('clicked', 1);
        return true;
    }

    SetEnabled(enabled) {
        return this.setAutoBrightness(enabled);
    }

    OpenPanel() {
        if (!this._qs?.menu)
            return 'no-menu';
        // Close expanded tile submenus first so the layout is clean and undimmed.
        try {
            this._qs.menu._activeMenu?.close?.({animate: false});
        } catch (e) {
        }
        this._placeRow();
        this._qs.menu.open(true);
        return 'open-requested';
    }

    ClosePanel() {
        if (!this._qs?.menu)
            return 'no-menu';
        try {
            this._qs.menu.close({animate: false});
        } catch (e) {
            try {
                this._qs.menu.close();
            } catch (e2) {
            }
        }
        return 'close-requested';
    }
}
