// Stand-in for resource:///org/gnome/shell/ui/quickSettings.js.
//
// It reproduces the parts the extension relies on: a QuickToggle with title,
// checked, icon-name and visible properties plus a clicked signal, and a
// SystemIndicator that owns its quickSettingsItems. Like the real
// SystemIndicator it deliberately has NO destroy(): addExternalIndicator()
// parents the items to the quick settings menu, so an indicator that does not
// destroy them leaves stale tiles behind.
import GObject from 'gi://GObject';

export const QuickToggle = GObject.registerClass({
    Properties: {
        'title': GObject.ParamSpec.string(
            'title', null, null, GObject.ParamFlags.READWRITE, null),
        'checked': GObject.ParamSpec.boolean(
            'checked', null, null, GObject.ParamFlags.READWRITE, false),
        'icon-name': GObject.ParamSpec.string(
            'icon-name', null, null, GObject.ParamFlags.READWRITE, null),
        'visible': GObject.ParamSpec.boolean(
            'visible', null, null, GObject.ParamFlags.READWRITE, true),
    },
    Signals: {
        'clicked': {},
    },
}, class QuickToggle extends GObject.Object {
    _init(params = {}) {
        super._init();
        this.destroyed = false;
        if (params.title !== undefined)
            this.title = params.title;
    }

    destroy() {
        this.destroyed = true;
    }
});

export const SystemIndicator = GObject.registerClass({
}, class SystemIndicator extends GObject.Object {
    _init() {
        super._init();
        this.quickSettingsItems = [];
    }

    // St.BoxLayout.destroy(): disposes this actor only. The quick settings items
    // live in the menu, not under this actor, so they survive it.
    destroy() {
        this.run_dispose();
    }
});
