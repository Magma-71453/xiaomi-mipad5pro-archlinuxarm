// Stand-in for resource:///org/gnome/shell/misc/systemActions.js. The runner
// installs the fake singleton on globalThis before the extension is enabled.
export function getDefault() {
    return globalThis.__systemActions;
}
