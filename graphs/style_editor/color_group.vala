// SPDX-License-Identifier: GPL-3.0-or-later
namespace Graphs {
    [GtkTemplate (ui = "/se/sjoerd/Graphs/ui/style-editor/color-group.ui")]
    private class StyleColorGroup : Adw.PreferencesGroup {
        [GtkChild]
        private unowned Gtk.ListBox color_box { get; }

        private ManagedArray<string> colors = new ManagedArray<string> ();

        public signal void colors_changed ();

        construct {
            var drop_target = new Gtk.DropTarget (typeof (StyleItemColorRow), Gdk.DragAction.MOVE);
            drop_target.drop.connect ((drop, val, x, y) => {
                var value_row = (StyleItemColorRow?) val.get_object ();
                var target_row = (StyleItemColorRow?) color_box.get_row_at_y ((int) y);
                // If value or the target row is null, do not accept the drop
                if (value_row == null || target_row == null) return false;

                // Reject if the value row is not from this instance
                if (value_row.color_group != this) return false;

                change_position (target_row.index, value_row.index);
                target_row.set_state_flags (Gtk.StateFlags.NORMAL, true);

                return true;
            });
            color_box.add_controller (drop_target);
        }

        public void set_colors (string[] colors) {
            this.colors = new ManagedArray<string>.take (colors);
            reload_color_boxes ();
        }

        [GtkCallback]
        private async void add_color () {
            var dialog = new Gtk.ColorDialog () { with_alpha = false };
            try {
                Gdk.RGBA? color = yield dialog.choose_rgba (get_root () as Gtk.Window, null, null);
                this.colors.append (Tools.rgba_to_hex (color));
                append_style_color_box (this.colors.length - 1);
                colors_changed.emit ();
            } catch {}
        }

        public string[] get_colors () {
            return this.colors.peek ();
        }

        public void change_position (int index1, int index2) {
            if (index1 == index2) return;
            this.colors.move_to (index1, index2);
            reload_color_boxes ();
            colors_changed.emit ();
        }

        private void append_style_color_box (int index) {
            var row = new StyleItemColorRow (this, index, this.colors[index]);
            row.color_removed.connect (() => {
                this.colors.remove_at (index);
                reload_color_boxes ();
                colors_changed.emit ();
            });
            row.color_changed.connect ((b, color) => {
                this.colors[index] = color;
                colors_changed.emit ();
            });

            double drag_x = 0.0;
            double drag_y = 0.0;

            var drop_controller = new Gtk.DropControllerMotion ();
            var drag_source = new Gtk.DragSource () {
                actions = Gdk.DragAction.MOVE
            };

            row.add_controller (drag_source);
            row.add_controller (drop_controller);

            // Drag handling
            drag_source.prepare.connect ((x, y) => {
                drag_x = x;
                drag_y = y;

                Value val = Value (typeof (StyleItemColorRow));
                val.set_object (row);

                return new Gdk.ContentProvider.for_value (val);
            });

            drag_source.drag_begin.connect ((drag) => {
                var drag_widget = new Gtk.ListBox ();
                drag_widget.set_size_request (row.get_width (), row.get_height ());
                drag_widget.add_css_class ("boxed-list");

                var drag_row = new StyleItemColorRow (this, index, this.colors[index]);

                drag_widget.append (drag_row);
                drag_widget.drag_highlight_row (drag_row);

                var icon = (Gtk.DragIcon) new Gtk.DragIcon.get_for_drag (drag);
                icon.child = drag_widget;
                var editor_box = (StyleEditorBox) get_ancestor (typeof (StyleEditorBox));
                StyleManager.apply_color_scheme (icon, editor_box.parameters);

                drag.set_hotspot ((int) drag_x, (int) drag_y);
            });

            // Update row visuals during DnD operation
            drop_controller.enter.connect (() => this.color_box.drag_highlight_row (row));
            drop_controller.leave.connect (() => this.color_box.drag_unhighlight_row ());

            this.color_box.append (row);
        }

        private void reload_color_boxes () {
            if (this.colors.is_empty ()) this.colors.append ("#000000");
            this.color_box.remove_all ();
            for (int i = 0; i < this.colors.length; i++) {
                append_style_color_box (i);
            }
        }
    }
}
