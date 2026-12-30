import GLib from 'gi://GLib';

import * as Main from 'resource:///org/gnome/shell/ui/main.js';
import {Extension} from 'resource:///org/gnome/shell/extensions/extension.js';

const HIDDEN_IFACES = ['ap0'];
const STATUS_JSON = ''${GLib.get_user_runtime_dir()}/elish-wifi-dedup-status.json'';

function writeJson(path, obj) {
    try {
        GLib.file_set_contents(path, JSON.stringify(obj, null, 2) + '\n');
    } catch (e) {
        logError(e, 'elish-wifi-dedup: write status json');
    }
}

function ifaceOf(device) {
    if (!device)
        return '';
    try {
        if (typeof device.get_iface === 'function')
            return device.get_iface() || '';
    } catch (_e) {}
    return device.interface || device.iface || '';
}

export default class WifiDedupExtension extends Extension {
    enable() {
        this._toggle = null;
        this._origShouldShow = null;
        this._timer = 0;
        this._menuOpenId = 0;

        this._hook();
        this._timer = GLib.timeout_add_seconds(GLib.PRIORITY_DEFAULT, 2, () => {
            if (!this._toggle)
                this._hook();
            this._applyFilter();
            return GLib.SOURCE_CONTINUE;
        });
    }

    _findToggle() {
        const qs = Main.panel.statusArea.quickSettings;
        if (qs?._network?._wirelessToggle)
            return qs._network._wirelessToggle;
        const net = Main.panel.statusArea.network;
        if (net?._wirelessToggle)
            return net._wirelessToggle;
        return null;
    }

    _hook() {
        if (this._toggle)
            return true;
        const toggle = this._findToggle();
        if (!toggle)
            return false;

        this._toggle = toggle;
        this._origShouldShow = toggle._shouldShowDevice;
        const orig = this._origShouldShow;

        // NMWirelessToggle inherits NMDeviceToggle._syncDeviceItem(), which
        // calls this._shouldShowDevice(device) to decide whether to create or
        // remove a device menu item. Intercepting here covers device-added,
        // state-changed, initial load and manual refresh paths.
        toggle._shouldShowDevice = device => {
            if (HIDDEN_IFACES.includes(ifaceOf(device)))
                return false;
            return orig.call(toggle, device);
        };

        this._menuOpenId = toggle.menu?.connect('open-state-changed', () => {
            this._applyFilter();
        }) ?? 0;

        this._applyFilter();
        return true;
    }

    _applyFilter() {
        if (!this._toggle)
            return;

        const toggle = this._toggle;
        let removedItems = 0;
        for (const [dev] of [...toggle._items.entries()]) {
            if (HIDDEN_IFACES.includes(ifaceOf(dev))) {
                toggle._removeDeviceItem(dev);
                removedItems++;
            }
        }

        // Differential self-test on a synthetic ap0 object that mirrors the
        // live STA device's state: original filter shows it, ours hides it.
        const sampleDev = toggle._nmDevices ? [...toggle._nmDevices][0] : null;
        let mockTest = null;
        if (sampleDev) {
            const mockAp0 = {
                get_iface: () => 'ap0',
                interface: 'ap0',
                state: sampleDev.state,
            };
            let originalSaysShow = null;
            try {
                originalSaysShow = this._origShouldShow.call(toggle, mockAp0);
            } catch (e) {
                originalSaysShow = `error: ${e}`;
            }
            let filteredSaysShow = null;
            try {
                filteredSaysShow = toggle._shouldShowDevice(mockAp0);
            } catch (e) {
                filteredSaysShow = `error: ${e}`;
            }
            mockTest = {
                mockedIface: 'ap0',
                stateCopiedFrom: ifaceOf(sampleDev),
                sampleDeviceState: sampleDev.state,
                originalShouldShow: originalSaysShow,
                filteredShouldShow: filteredSaysShow,
            };
        }

        const itemIfaces = [];
        const visibleItemIfaces = [];
        const itemNames = [];
        for (const [dev, item] of toggle._items.entries()) {
            const iface = ifaceOf(dev);
            itemIfaces.push(iface);
            itemNames.push(String(item?.title ?? item?.name ?? item?._deviceName ?? ''));
            if ((item?.actor ?? item)?.visible)
                visibleItemIfaces.push(iface);
        }
        const nmDeviceIfaces = toggle._nmDevices ? [...toggle._nmDevices].map(ifaceOf) : [];

        writeJson(STATUS_JSON, {
            extension: 'elish-wifi-dedup@elish',
            hooked: true,
            filtered: true,
            statusAreaKeys: Object.keys(Main.panel.statusArea),
            menuSectionChildCount: toggle._itemsSection?.box ? toggle._itemsSection.box.get_n_children() : 0,
            menuItemIfaces: itemIfaces,
            visibleMenuItemIfaces: visibleItemIfaces,
            menuItemTitles: itemNames,
            nmDeviceIfaces,
            ap0InMenuItems: itemIfaces.includes('ap0'),
            ap0InVisibleMenuItems: visibleItemIfaces.includes('ap0'),
            wlp1s0InMenuItems: itemIfaces.includes('wlp1s0'),
            hiddenIfaces: HIDDEN_IFACES,
            lastRemovedCount: removedItems,
            mockAp0DifferentialTest: mockTest,
            timestamp: new Date().toISOString(),
        });
    }

    disable() {
        if (this._timer) {
            GLib.source_remove(this._timer);
            this._timer = 0;
        }
        const toggle = this._toggle;
        if (toggle) {
            if (this._menuOpenId && toggle.menu) {
                try {
                    toggle.menu.disconnect(this._menuOpenId);
                } catch (_e) {}
                this._menuOpenId = 0;
            }
            if (this._origShouldShow) {
                try {
                    // Restore prototype method lookup cleanly.
                    delete toggle._shouldShowDevice;
                } catch (_e) {
                    toggle._shouldShowDevice = this._origShouldShow;
                }
            }
            // Re-run the original policy so devices hidden by us (e.g. ap0)
            // immediately get their menu items recreated for A/B visibility.
            if (toggle._nmDevices) {
                for (const dev of [...toggle._nmDevices]) {
                    try {
                        toggle._syncDeviceItem(dev);
                    } catch (_e) {}
                }
            }
        }

        const itemIfaces = [];
        const visibleItemIfaces = [];
        if (toggle?._items) {
            for (const [dev, item] of toggle._items.entries()) {
                const iface = ifaceOf(dev);
                itemIfaces.push(iface);
                if ((item?.actor ?? item)?.visible)
                    visibleItemIfaces.push(iface);
            }
        }

        this._toggle = null;
        this._origShouldShow = null;
        writeJson(STATUS_JSON, {
            extension: 'elish-wifi-dedup@elish',
            hooked: false,
            filtered: false,
            menuItemIfaces: itemIfaces,
            visibleMenuItemIfaces: visibleItemIfaces,
            ap0InMenuItems: itemIfaces.includes('ap0'),
            ap0InVisibleMenuItems: visibleItemIfaces.includes('ap0'),
            wlp1s0InMenuItems: itemIfaces.includes('wlp1s0'),
            timestamp: new Date().toISOString(),
        });
    }
}
