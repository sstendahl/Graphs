// SPDX-License-Identifier: GPL-3.0-or-later
namespace Graphs {
    /**
     * UI Widget for SQL file import
     */
    [GtkTemplate (ui = "/se/sjoerd/Graphs/ui/import/sql/main-group.ui")]
    private class SqlGroup : Adw.PreferencesGroup {
        [GtkChild]
        public unowned Adw.ComboRow table_row { get; }
        [GtkChild]
        public unowned Adw.ComboRow column_x { get; }
        [GtkChild]
        public unowned Adw.ComboRow column_y { get; }
        [GtkChild]
        public unowned Adw.SwitchRow unix_time { get; }
        [GtkChild]
        public unowned Adw.SwitchRow use_xerr { get; }
        [GtkChild]
        public unowned Adw.SwitchRow use_yerr { get; }
        [GtkChild]
        public unowned Adw.ComboRow column_xerr { get; }
        [GtkChild]
        public unowned Adw.ComboRow column_yerr { get; }
        [GtkChild]
        public unowned Gtk.Label no_numeric_warning { get; }

        private DatabaseReader db_reader;
        private ImportSettings settings;
        private bool is_initial_setup = true;

        public SqlGroup (ImportSettings settings) {
            this.db_reader = (DatabaseReader) settings.get_item ("reader");
            this.settings = settings;

            try {
                setup_ui ();
            } catch (ParseError e) {
                warning ("Could not load SQL columns: %s", e.message);
            }
        }

        private void setup_ui () throws ParseError {
            unowned string[] tables = db_reader.table_names;
            string table_name = settings.get_string ("table-name");

            var table_model = new Gtk.StringList (tables);
            table_row.set_model (table_model);
            table_row.set_selected (table_model.find (table_name));
            unix_time.set_active (settings.get_boolean ("unix-time"));
            use_xerr.set_active (settings.get_boolean ("use-xerr"));
            use_yerr.set_active (settings.get_boolean ("use-yerr"));
            update_columns ();
            is_initial_setup = false;
        }

        [GtkCallback]
        private void on_table_changed () {
            if (is_initial_setup) return;
            var selected_item = (Gtk.StringObject) table_row.get_selected_item ();
            if (selected_item == null) return;

            settings.set_string ("table-name", selected_item.get_string ());
            try {
                update_columns ();
            } catch (ParseError e) {
                warning ("Could not update columns: %s", e.message);
            }
        }

        [GtkCallback]
        private void on_unix_time_toggled () {
            if (is_initial_setup) return;
            settings.set_boolean ("unix-time", unix_time.get_active ());
        }

        [GtkCallback]
        private void on_err_toggled () {
            if (is_initial_setup) return;
            settings.set_boolean ("use-xerr", use_xerr.get_active ());
            settings.set_boolean ("use-yerr", use_yerr.get_active ());
        }

        [GtkCallback]
        private void on_columns_changed () {
            if (is_initial_setup) return;
            var selected_x = (Gtk.StringObject) column_x.get_selected_item ();
            var selected_y = (Gtk.StringObject) column_y.get_selected_item ();

            if (selected_x == null || selected_y == null) return;
            settings.set_string ("x-column", selected_x.get_string ());
            settings.set_string ("y-column", selected_y.get_string ());

            var selected_xerr = (Gtk.StringObject) column_xerr.get_selected_item ();
            var selected_yerr = (Gtk.StringObject) column_yerr.get_selected_item ();
            if (selected_xerr != null) {
                settings.set_string ("xerr-column", selected_xerr.get_string ());
            }
            if (selected_yerr != null) {
                settings.set_string ("yerr-column", selected_yerr.get_string ());
            }
        }

        private void update_columns () throws ParseError {
            string x_column = settings.get_string ("x-column");
            string y_column = settings.get_string ("y-column");
            string xerr_column = settings.get_string ("xerr-column");
            string yerr_column = settings.get_string ("yerr-column");
            string table_name = settings.get_string ("table-name");
            string[] columns = db_reader.get_numeric_columns (table_name);

            if (columns.length == 0) {
                no_numeric_warning.visible = true;
                column_x.sensitive = false;
                column_y.sensitive = false;
            } else {
                no_numeric_warning.visible = false;
                column_x.sensitive = true;
                column_y.sensitive = true;
            }

            var column_model = new Gtk.StringList (columns);
            column_x.set_model (column_model);
            column_y.set_model (column_model);
            column_xerr.set_model (column_model);
            column_yerr.set_model (column_model);

            uint found = 0;
            for (int i = 0; i < columns.length; i++) {
                if (columns[i] == x_column) {
                    column_x.set_selected (i);
                    found++;
                }
                if (columns[i] == y_column) {
                    column_y.set_selected (i);
                    found++;
                }
                if (columns[i] == xerr_column) {
                    column_xerr.set_selected (i);
                    found++;
                }
                if (columns[i] == yerr_column) {
                    column_yerr.set_selected (i);
                    found++;
                }
                if (found == 4) break;
            }
        }
    }
}
