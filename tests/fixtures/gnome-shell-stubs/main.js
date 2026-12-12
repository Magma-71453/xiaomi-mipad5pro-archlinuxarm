// Minimal stand-in for resource:///org/gnome/shell/ui/main.js so the extension
// can be exercised by plain gjs. Only what extension.js touches is provided.
export const panel = {
    statusArea: {
        quickSettings: {
            indicators: [],
            addExternalIndicator(indicator) {
                this.indicators.push(indicator);
            },
        },
    },
};
