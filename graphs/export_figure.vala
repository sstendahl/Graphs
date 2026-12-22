// SPDX-License-Identifier: GPL-3.0-or-later
namespace Graphs {
    private enum ExportFormat {
        EPS,
        GIF,
        JPEG,
        PDF,
        PNG,
        PS,
        SVG,
        WEBP;

        public bool can_animate () {
            return this == GIF || this == WEBP;
        }
    }

    /**
     * Export figure dialog
     */
    [GtkTemplate (ui = "/se/sjoerd/Graphs/ui/export-figure.ui")]
    private class ExportFigureDialog : Adw.Dialog {

        [GtkChild]
        private unowned Adw.SwitchRow transparent { get; }

        [GtkChild]
        private unowned Adw.ComboRow file_format { get; }

        [GtkChild]
        private unowned Adw.ComboRow variable { get; }

        [GtkChild]
        private unowned Adw.SwitchRow value_in_title { get; }

        [GtkChild]
        private unowned Adw.SpinRow width { get; }

        [GtkChild]
        private unowned Adw.SpinRow height { get; }

        private Window window;
        private Settings settings;
        private VariableItem?[] variables = {null};

        public ExportFigureDialog (Window window) {
            Object ();
            this.window = window;
            this.settings = Application.get_settings_child ("export-figure");

            file_format.set_selected (settings.get_enum ("file-format"));
            value_in_title.set_active (settings.get_boolean ("value-in-title"));
            transparent.set_active (settings.get_boolean ("transparent"));
            width.set_value (settings.get_int ("width"));
            height.set_value (settings.get_int ("height"));

            var names = new Gtk.StringList ({C_("variable", "None")});
            foreach (Item item in window.data) {
                var variable_item = item as VariableItem;
                if (variable_item == null || !variable_item.has_range ()) continue;
                variables += variable_item;
                names.append (variable_item.variable);
            }
            variable.set_model (names);

            file_format.notify["selected"].connect (update_rows);
            variable.notify["selected"].connect (update_rows);
            update_rows ();
            present (window);
        }

        private void update_rows () {
            var format = (ExportFormat) file_format.get_selected ();
            variable.set_visible (variables.length > 1 && format.can_animate ());
            if (!variable.get_visible ()) variable.set_selected (0);
            value_in_title.set_visible (variable.get_selected () > 0);
            transparent.set_visible (variable.get_selected () == 0);
        }

        [GtkCallback]
        private void on_use_window_size () {
            width.set_value (window.canvas.get_width ());
            height.set_value (window.canvas.get_height ());
        }

        [GtkCallback]
        private void on_accept () {
            unowned string filename = C_("filename", "Exported Figure");
            string old_suffix = settings.get_string ("file-format");
            settings.set_enum ("file-format", (int) file_format.get_selected ());
            string suffix = settings.get_string ("file-format");

            var dialog = new Gtk.FileDialog ();
            dialog.set_initial_name (@"$filename.$suffix");
            dialog.set_accept_label (_("Export"));
            ListStore filter_store = new ListStore (typeof (Gtk.FileFilter));
            var filter = new Gtk.FileFilter ();
            var selected = (Gtk.StringObject) file_format.get_selected_item ();
            filter.name = selected.get_string ();
            filter.add_suffix (suffix);
            filter_store.append (filter);
            dialog.set_filters (filter_store);
            dialog.save.begin (window, null, (d, r) => {
                try {
                    File file = dialog.save.end (r);

                    settings.set_string ("file-format", suffix);
                    settings.set_boolean ("value-in-title", value_in_title.get_active ());
                    settings.set_boolean ("transparent", transparent.get_active ());
                    settings.set_int ("width", (int) width.get_value ());
                    settings.set_int ("height", (int) height.get_value ());

                    var animated = variables[variable.get_selected ()];
                    if (animated != null) window.add_toast_string (_("Exporting Animation…"));
                    PythonHelper.export_figure.begin (file, settings, window.data, animated, () => {
                        window.add_toast_string_with_file (
                            _("Exported Figure"), file
                        );
                    });

                    close ();
                } catch {
                    settings.set_string ("file-format", old_suffix);
                }
            });
        }
    }
}
