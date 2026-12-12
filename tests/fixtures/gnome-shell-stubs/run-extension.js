// Loads the real extension.js against stub shell modules and checks that the
// switch writes and follows org.gnome.settings-daemon.peripherals.touchscreen
// orientation-lock. Run by tests/test-autorotate-toggle.sh with a throwaway
// GSETTINGS_BACKEND=keyfile database, never the real session settings.

import Gio from 'gi://Gio';
import GLib from 'gi://GLib';
import GObject from 'gi://GObject';

import {panel} from './stub-main.js';

const SCHEMA = 'org.gnome.settings-daemon.peripherals.touchscreen';
const KEY = 'orientation-lock';

// What shell's SystemActions exposes; can-lock-orientation is true when mutter
// manages the panel itself, and the extension must then hide its own toggle.
const FakeSystemActions = GObject.registerClass({
    Properties: {
        'can-lock-orientation': GObject.ParamSpec.boolean(
            'can-lock-orientation', null, null, GObject.ParamFlags.READWRITE, false),
    },
}, class FakeSystemActions extends GObject.Object {});
globalThis.__systemActions = new FakeSystemActions();

const {default: AutoRotateExtension} = await import('./extension.js');

function check(condition, message) {
    if (!condition)
        throw new Error(message);
}

const settings = new Gio.Settings({schema_id: SCHEMA});
settings.reset(KEY);
check(settings.get_boolean(KEY) === false, 'orientation-lock should default to false');

const extension = new AutoRotateExtension({uuid: 'elish-autorotate@elish'});
extension.enable();

check(panel.statusArea.quickSettings.indicators.length === 1,
    'enable() must add exactly one quick settings indicator');
const indicator = panel.statusArea.quickSettings.indicators[0];
check(indicator.quickSettingsItems.length === 1,
    'the indicator must own exactly one quick settings item');
const toggle = indicator.quickSettingsItems[0];

const expectedTitle = GLib.dgettext('gnome-shell', 'Auto Rotate');
check(toggle.title === expectedTitle,
    `title ${toggle.title} is not gnome-shell's translation ${expectedTitle}`);
check(toggle.checked === true, 'unlocked must render as checked');
check(toggle.iconName === 'rotation-allowed-symbolic',
    `unlocked icon is ${toggle.iconName}`);
check(toggle.visible === true,
    'the toggle must be visible while mutter does not manage the panel');

// Clicking the switch locks rotation.
toggle.emit('clicked');
check(settings.get_boolean(KEY) === true, 'click must set orientation-lock');
check(toggle.checked === false, 'locked must render as unchecked');
check(toggle.iconName === 'rotation-locked-symbolic',
    `locked icon is ${toggle.iconName}`);

// Clicking again unlocks it.
toggle.emit('clicked');
check(settings.get_boolean(KEY) === false, 'second click must clear orientation-lock');
check(toggle.checked === true, 'unlocked must render as checked again');

// A change made elsewhere (gsettings, another session) moves the switch.
settings.set_boolean(KEY, true);
check(toggle.checked === false, 'external lock must update the switch');
settings.set_boolean(KEY, false);
check(toggle.checked === true, 'external unlock must update the switch');

// Duplicate guard: mutter taking over the panel hides our toggle.
globalThis.__systemActions.can_lock_orientation = true;
check(toggle.visible === false,
    'the toggle must hide when mutter manages the panel');
globalThis.__systemActions.can_lock_orientation = false;
check(toggle.visible === true, 'the toggle must come back when mutter does not');

// disable() must destroy the tiles themselves: the real SystemIndicator has no
// destroy() and the items are parented to the quick settings menu.
const items = indicator.quickSettingsItems.slice();
check(items.length === 1, 'expected exactly one quick settings item before disable');
extension.disable();
check(items.every(item => item.destroyed),
    'disable() must destroy the quick settings items');
check(indicator.quickSettingsItems.length === 0,
    'disable() must drop the indicator\'s references to the items');

print('extension stub test: ok');
