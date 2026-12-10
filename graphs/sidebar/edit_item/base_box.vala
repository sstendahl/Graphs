// SPDX-License-Identifier: GPL-3.0-or-later
namespace Graphs {
    [GtkTemplate (ui = "/se/sjoerd/Graphs/ui/sidebar/edit-item/base.ui")]
    private class EditItemBaseBox : Gtk.Box {
        [GtkChild]
        private unowned Adw.EntryRow name_entry { get; }
        [GtkChild]
        private unowned Adw.ComboRow xposition { get; }
        [GtkChild]
        private unowned Adw.ComboRow yposition { get; }
        [GtkChild]
        private unowned Adw.SwitchRow legend { get; }

        public EditItemBaseBox (Item item, Data data) {
            item.bind_property (
                "name",
                name_entry,
                "text",
                BindingFlags.SYNC_CREATE | BindingFlags.BIDIRECTIONAL
            );
            item.bind_property (
                "xposition",
                xposition,
                "selected",
                BindingFlags.SYNC_CREATE | BindingFlags.BIDIRECTIONAL
            );
            item.bind_property (
                "yposition",
                yposition,
                "selected",
                BindingFlags.SYNC_CREATE | BindingFlags.BIDIRECTIONAL
            );

            var other_x = item.xposition == XPosition.BOTTOM ? XPosition.TOP : XPosition.BOTTOM;
            var other_y = item.yposition == YPosition.LEFT ? YPosition.RIGHT : YPosition.LEFT;
            xposition.set_sensitive (data.axis_accepts (true, other_x, item.xunit));
            yposition.set_sensitive (data.axis_accepts (false, other_y, item.yunit));

            if (item is LegendableItem) {
                item.bind_property (
                    "legend",
                    legend,
                    "active",
                    BindingFlags.SYNC_CREATE | BindingFlags.BIDIRECTIONAL
                );
                legend.visible = true;
            }
        }
    }
}
