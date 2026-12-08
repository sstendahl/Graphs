// SPDX-License-Identifier: GPL-3.0-or-later
namespace Graphs {

    public errordomain ProjectParseError {
        INVALID_PROJECT,
        LEGACY_MIGRATION_DISALLOWED,
        BETA_DISALLOWED
    }

    [Flags]
    public enum ProjectParseFlags {
        NONE = 0,
        ALLOW_LEGACY_MIGRATION = 1 << 0,
        ALLOW_BETA = 1 << 1
    }

    public class Project {
        private FigureSettings _figure_settings;
        private ItemCopy[] _items;
        private DataHistoryState[] _data_history_states;
        private int _data_history_pos;
        private Limits[] _view_history_states;
        private int _view_history_pos;

        public Project (
            FigureSettings figure_settings,
            owned ItemCopy[] items,
            owned DataHistoryState[] data_history_states,
            int data_history_pos,
            owned Limits[] view_history_states,
            int view_history_pos
        ) {
            this._figure_settings = figure_settings;
            this._items = (owned) items;
            this._data_history_states = (owned) data_history_states;
            this._data_history_pos = data_history_pos;
            this._view_history_states = (owned) view_history_states;
            this._view_history_pos = view_history_pos;
        }

        public FigureSettings figure_settings () {
            return _figure_settings;
        }

        public unowned ItemCopy[] items () {
            return _items;
        }

        public unowned DataHistoryState[] data_history_states () {
            return _data_history_states;
        }

        public int data_history_pos () {
            return _data_history_pos;
        }

        public unowned Limits[] view_history_states () {
            return _view_history_states;
        }

        public int view_history_pos () {
            return _view_history_pos;
        }

        public static Gtk.FileFilter get_project_file_filter () {
            return Tools.create_file_filter (
                C_("file-filter", "Graphs Project File"), "graphs"
            );
        }

        private static void _save (Window window) {
            window.data.save ();
            window.add_toast_string_with_file (
                _("Saved Project"), window.data.file
            );
        }

        private static ListModel get_project_file_filters () {
            return Tools.create_file_filters (false, get_project_file_filter ());
        }

        public static async bool save (Window window, bool require_dialog) {
            if (window.data.file != null && !require_dialog) {
                _save (window);
                return true;
            }
            var dialog = new Gtk.FileDialog ();
            dialog.set_filters (get_project_file_filters ());
            dialog.set_initial_name (_("Project") + ".graphs");
            try {
                window.data.file = yield dialog.save (window, null);
                _save (window);
                return true;
            } catch {
                return false;
            }
        }

        public static async bool load (
            Window window, Data data, File file, ProjectParseFlags flags = ProjectParseFlags.NONE
        ) {
            try {
                data.load (file, flags);
                return true;
            } catch (ProjectParseError e) {
                // Handle warnings & general error
                unowned string dialog_name;
                ProjectParseFlags new_flags;
                switch (e.code) {
                    case ProjectParseError.LEGACY_MIGRATION_DISALLOWED:
                        dialog_name = "legacy_migration_disallowed";
                        new_flags = flags | ProjectParseFlags.ALLOW_LEGACY_MIGRATION;
                        break;
                    case ProjectParseError.BETA_DISALLOWED:
                        dialog_name = "beta_disallowed";
                        new_flags = flags | ProjectParseFlags.ALLOW_BETA;
                        break;
                    default:
                        var error_dialog = (Adw.AlertDialog) Tools.build_dialog ("invalid_project");
                        error_dialog.set_body (e.message);
                        error_dialog.present (window);
                        return false;
                    }
                var dialog = (Adw.AlertDialog) Tools.build_dialog (dialog_name);
                unowned string response = yield dialog.choose (window, null);
                if (response != "continue") return false;
                return yield load (window, data, file, new_flags);
            }
        }

        public static async void open (Window window) {
            var dialog = new Gtk.FileDialog ();
            dialog.set_filters (get_project_file_filters ());
            try {
                var file = yield dialog.open (window, null);
                if (!window.data.unsaved && window.data.file == null && !window.importing) {
                    yield load (window, window.data, file);
                    return;
                }

                var application = (Application) GLib.Application.get_default ();
                Window new_window = application.create_main_window ();
                if (yield load (window, new_window.data, file)) {
                    new_window.present ();
                    return;
                };
                application.on_main_window_closed (new_window);
            } catch {}
        }

        private static void clear (Window window) {
            window.cancel_imports ();
            window.data.clear ();
        }

        public static void close (Window window) {
            if (!window.data.unsaved) {
                clear (window);
                return;
            }
            var dialog = (Adw.AlertDialog) Tools.build_dialog ("save_project_changes");
            dialog.response.connect ((d, response) => {
                switch (response) {
                    case "discard": {
                        clear (window);
                        break;
                    }
                    case "save": {
                        save.begin (window, false, (o, result) => {
                            if (save.end (result)) {
                                clear (window);
                            }
                        });
                        break;
                    }
                }
            });
            dialog.present (window);
        }
    }
}
