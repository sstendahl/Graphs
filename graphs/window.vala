// SPDX-License-Identifier: GPL-3.0-or-later
namespace Graphs {
    private class ImportJob {
        public ImportSettings settings;
        public Item[]? items = null;
        public bool done = false;

        public ImportJob (ImportSettings settings) {
            this.settings = settings;
        }
    }

    private const string WINDOW_CSS_TEMPLATE = ".canvas-view#%s {color: %s; background-color: %s;}";

    /**
     * Main window
     */
    [GtkTemplate (ui = "/se/sjoerd/Graphs/ui/window.ui")]
    public class Window : Adw.ApplicationWindow {

        [GtkChild]
        private unowned Gtk.Button view_back_button { get; }

        [GtkChild]
        private unowned Gtk.Button view_forward_button { get; }

        [GtkChild]
        private unowned Gtk.Button optimize_limits_button { get; }

        [GtkChild]
        public unowned Adw.OverlaySplitView overlay_split_view { get; }

        [GtkChild]
        private unowned Adw.ToastOverlay toast_overlay { get; }

        [GtkChild]
        private unowned Adw.WindowTitle content_title { get; }

        [GtkChild]
        private unowned Gtk.Overlay drag_overlay { get; }

        [GtkChild]
        private unowned Gtk.Revealer drag_revealer { get; }

        [GtkChild]
        private unowned Adw.ToolbarView content_view { get; }

        [GtkChild]
        private unowned Adw.NavigationView sidebar_navigation_view { get; }

        [GtkChild]
        private unowned MainSidebarPage main_page { get; }

        [GtkChild]
        private unowned EditItemPage edit_page { get; }


        public Data data { get; construct set; }
        protected Gtk.EventControllerKey key_controller { get; private set; }

        public Mode mode {
            get { return main_page.mode; }
            set { main_page.mode = value; }
        }

        public Canvas canvas {
            get { return (Canvas) toast_overlay.get_child (); }
        }

        public bool is_main_view {
            get { return sidebar_navigation_view.get_visible_page () == main_page; }
        }

        public bool importing {
            get { return !_imports.is_empty (); }
        }

        private bool _force_close = false;
        private uint _inhibit_cookie = 0;
        private FigureSettingsPage figure_settings_page;
        private Gtk.CssProvider css_provider;
        private Queue<ImportJob> _imports = new Queue<ImportJob> ();
        private Cancellable _import_cancellable = new Cancellable ();

        construct {
            this.data = new Data ();

            this.css_provider = new Gtk.CssProvider ();
            Gtk.StyleContext.add_provider_for_display (
                Gdk.Display.get_default (), css_provider, Gtk.STYLE_PROVIDER_PRIORITY_APPLICATION
            );
            content_view.set_name (Application.get_next_css_name ());

            this.key_controller = new Gtk.EventControllerKey ();
            ((Gtk.Widget) this).add_controller (key_controller);

            var item_drop_target = new Gtk.DropTarget (typeof (Gtk.ListBoxRow), Gdk.DragAction.MOVE);
            item_drop_target.drop.connect ((drop, val, x, y) => {
                var value_row = (Gtk.ListBoxRow?) val.get_object ();
                var target_row = main_page.item_list.get_row_at_y ((int) y);
                // If value or the target row is null, do not accept the drop
                if (value_row == null || target_row == null) return false;

                // Reject if the value row is not from this instance
                if (value_row.get_parent () != main_page.item_list) return false;

                // Imports that are in progress are not items yet
                if (target_row is ImportingItemBox) return false;

                data.change_position (target_row.get_index (), value_row.get_index ());
                data.add_history_state ();
                data.add_view_history_state ();
                target_row.set_state_flags (Gtk.StateFlags.NORMAL, true);

                return true;
            });
            main_page.item_list.add_controller (item_drop_target);

            var file_drop_target = new Gtk.DropTarget (typeof (Gdk.FileList), Gdk.DragAction.COPY);
            file_drop_target.notify["current-drop"].connect (() => {
                bool reveal = file_drop_target.current_drop != null;
                drag_revealer.reveal_child = reveal;
                if (reveal) {
                    drag_overlay.child.add_css_class ("blurred");
                } else {
                    drag_overlay.child.remove_css_class ("blurred");
                }
            });
            file_drop_target.drop.connect ((drop, val, x, y) => {
                var file_list = ((Gdk.FileList) val).get_files ();
                var settings_list = new ListStore (typeof (ImportSettings));
                foreach (File file in file_list) {
                    settings_list.append (DataImporter.get_settings_for_file (file));
                }
                new ImportDialog (this, settings_list);
                return true;
            });
            drag_overlay.add_controller (file_drop_target);

            sidebar_navigation_view.pushed.connect (() => {
                notify_property ("is_main_view");
                update_history_actions ();
                update_close_project_action ();
            });
            sidebar_navigation_view.popped.connect ((view, page) => {
                if (is_main_view) data.add_history_state ();
                notify_property ("is_main_view");
                update_history_actions ();
                update_close_project_action ();
            });

            Actions.setup_local (this);

            main_page.operations = new Operations (this);

            data.notify["can-undo"].connect (update_history_actions);
            data.notify["can-redo"].connect (update_history_actions);
            update_history_actions ();
            update_close_project_action ();

            data.items_changed.connect (on_items_changed);
            data.selection_changed.connect (on_selection_changed);
            data.notify["unsaved"].connect (on_unsaved_change);
            data.style_changed.connect (on_style_changed);
            data.items_rejected.connect (on_items_rejected);

            on_items_changed ();
            on_unsaved_change ();
            on_style_changed ();

#if DEBUG
            add_css_class ("devel");
            main_page.set_title (_("Graphs (Development)"));
#endif
        }

        private void update_history_actions () {
            bool enable = is_main_view;
            var undo_action = (SimpleAction) lookup_action ("undo");
            var redo_action = (SimpleAction) lookup_action ("redo");
            undo_action.set_enabled (enable && data.can_undo);
            redo_action.set_enabled (enable && data.can_redo);
        }

        private void update_close_project_action () {
            var close_action = (SimpleAction) lookup_action ("close-project");
            close_action.set_enabled (data.file != null && is_main_view);
        }

        /**
         * Inhibit session end when there is unsaved data present.
         * Disable save actions if there is no unsaved data.
         * Update window title.
         */
        private void on_unsaved_change () {
            update_close_project_action ();
            string title;
            string path;
            if (data.file == null) {
                title = _("Untitled Project");
                path = _("Draft");
            } else {
                title = Tools.get_filename (data.file);
                path = Tools.get_friendly_path (data.file);
            }
            // Translators: Window title that will be formatted with the project name.
            set_title (_("Graphs — %s").printf (title));
            content_title.set_subtitle (path);

            var save_action = (SimpleAction) lookup_action ("save-project");
            var save_as_action = (SimpleAction) lookup_action ("save-project-as");
            if (data.unsaved) {
                if (_inhibit_cookie == 0) _inhibit_cookie = application.inhibit (
                    this,
                    Gtk.ApplicationInhibitFlags.LOGOUT,
                    title
                );
                save_action.set_enabled (true);
                save_as_action.set_enabled (true);
                content_title.set_title ("• " + title);
            } else {
                if (_inhibit_cookie > 0) {
                    application.uninhibit (_inhibit_cookie);
                    _inhibit_cookie = 0;
                }
                save_action.set_enabled (false);
                save_as_action.set_enabled (data.file != null);
                content_title.set_title (title);
            }
        }

        private void on_items_changed () {
            main_page.item_list.remove_all ();
            var export_data_action = (SimpleAction) lookup_action ("export-data");
            var optimize_limits_action = (SimpleAction) lookup_action ("optimize-limits");
            main_page.set_show_empty_data_page (data.is_empty () && _imports.is_empty ());
            if (data.is_empty ()) {
                main_page.operations.shift_button.set_sensitive (false);
                main_page.operations.smoothen_button.set_sensitive (false);
                main_page.operations.set_cut_sensitivity (false);
                main_page.operations.set_entry_sensitivity (false);
                export_data_action.set_enabled (false);
                optimize_limits_action.set_enabled (false);
                append_import_rows ();
                return;
            }
            bool items_selected = false;
            bool data_items_selected = false;
            uint index = 0;
            foreach (Item item in data) {
                if (item is VariableItem) {
                    append_variable_row ((VariableItem) item);
                    index++;
                    continue;
                }
                bool data_item = item is DataItem;
                append_item_row (item, index, data_item);

                items_selected = items_selected || item.selected;
                data_items_selected = data_items_selected || (item.selected && data_item);
                index++;
            }
            append_import_rows ();
            main_page.operations.shift_button.set_sensitive (items_selected);
            main_page.operations.smoothen_button.set_sensitive (data_items_selected);
            main_page.operations.set_cut_sensitivity (data_items_selected && mode == Mode.SELECT);
            main_page.operations.set_entry_sensitivity (items_selected);
            export_data_action.set_enabled (items_selected);
            optimize_limits_action.set_enabled (true);
        }

        public void on_selection_changed () {
            var export_data_action = (SimpleAction) lookup_action ("export-data");
            if (data.is_empty ()) {
                main_page.operations.shift_button.set_sensitive (false);
                main_page.operations.smoothen_button.set_sensitive (false);
                main_page.operations.set_cut_sensitivity (false);
                main_page.operations.set_entry_sensitivity (false);
                export_data_action.set_enabled (false);
                return;
            }
            bool items_selected = false;
            bool data_items_selected = false;
            foreach (Item item in data) {
                if (item is VariableItem) continue;
                bool data_item = item is DataItem;

                items_selected = items_selected || item.selected;
                data_items_selected = data_items_selected || (item.selected && data_item);
                if (items_selected && data_items_selected) break;
            }
            main_page.operations.shift_button.set_sensitive (items_selected);
            main_page.operations.smoothen_button.set_sensitive (data_items_selected);
            main_page.operations.set_cut_sensitivity (data_items_selected && mode == Mode.SELECT);
            main_page.operations.set_entry_sensitivity (items_selected);
            export_data_action.set_enabled (items_selected);
        }

        private void on_items_rejected (string[] names) {
            if (names.length == 1) {
                // Translators: Formatted with the item name
                add_toast_string (
                    _("Could not add %s, dates and numbers cannot share an axis").printf (names[0])
                );
            } else {
                add_toast_string (
                    ngettext (
                        "Could not add %d item, dates and numbers cannot share an axis",
                        "Could not add %d items, dates and numbers cannot share an axis",
                        names.length
                    ).printf (names.length)
                );
            }
        }

        private void on_style_changed () {
            var style_params = data.selected_style_params;
            string css = WINDOW_CSS_TEMPLATE.printf (content_view.name, style_params.data.text_color, style_params.data.outline_color);
            css_provider.load_from_string (css);

            var figure_settings = data.figure_settings;
            StyleManager.apply_color_scheme (
                this, figure_settings.use_custom_style ? style_params : null
            );

            var canvas = PythonHelper.create_canvas (data.selected_style_params, data, true, figure_settings);

            if (canvas == null) return;

            var old_canvas = toast_overlay.get_child () as Canvas;
            if (old_canvas != null) {
                PythonHelper.run_method (old_canvas.figure, "detach");
            }

            figure_settings.bind_property ("min-selected", canvas, "min-selected", 1 | 2);
            figure_settings.bind_property ("max-selected", canvas, "max-selected", 1 | 2);

            canvas.edit_request.connect ((cv, label_id) => {
                open_figure_settings (label_id);
            });
            canvas.view_changed.connect (data.add_view_history_state);
            canvas.legend_moved.connect (() => {
                if (is_main_view) data.add_history_state ();
            });

            canvas.bind_property ("mode", this, "mode", 2);
            toast_overlay.set_child (canvas);
            canvas.grab_focus ();
        }

        private delegate Gtk.ListBoxRow DragRowFactory ();

        private void append_item_row (Item item, uint index, bool is_data_item) {
            var row = new ItemBox (this, item, index);
            row.setup_interactions (is_data_item);
            setup_drag (row, () => new ItemBox (this, item, index));

            row.activated.connect (() => {
                edit_item (item);
            });

            main_page.item_list.append (row);
        }

        private void append_variable_row (VariableItem item) {
            var row = new VariableBox (this, item);
            setup_drag (row, () => new VariableBox (this, item));

            row.activated.connect (() => {
                if (item.is_animating ()) {
                    item.stop_animation ();
                    data.add_history_state ();
                }
                edit_item (item);
            });
            main_page.item_list.append (row);
        }

        private void setup_drag (Gtk.ListBoxRow row, owned DragRowFactory create_drag_row) {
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

                Value val = Value (typeof (Gtk.ListBoxRow));
                val.set_object (row);

                return new Gdk.ContentProvider.for_value (val);
            });

            drag_source.drag_begin.connect ((drag) => {
                var drag_widget = new Gtk.ListBox ();
                drag_widget.set_size_request (row.get_width (), row.get_height ());
                drag_widget.add_css_class ("boxed-list");

                var drag_row = create_drag_row ();

                drag_widget.append (drag_row);
                drag_widget.drag_highlight_row (drag_row);

                var icon = (Gtk.DragIcon) new Gtk.DragIcon.get_for_drag (drag);
                icon.child = drag_widget;

                drag.set_hotspot ((int) drag_x, (int) drag_y);
            });

            // Update row visuals during DnD operation
            drop_controller.enter.connect (() => main_page.item_list.drag_highlight_row (row));
            drop_controller.leave.connect (() => main_page.item_list.drag_unhighlight_row ());
        }

        private void append_import_rows () {
            foreach (unowned ImportJob job in _imports.head) {
                main_page.item_list.append (new ImportingItemBox (job.settings.filename));
            }
        }

        public void import_files (ListModel settings_list) {
            StyleParameters style = data.selected_style_params;
            for (uint i = 0; i < settings_list.get_n_items (); i++) {
                var job = new ImportJob ((ImportSettings) settings_list.get_item (i));
                _imports.push_tail (job);
                DataImporter.parse_async.begin (job.settings, style, _import_cancellable, (o, result) => {
                    try {
                        job.items = DataImporter.parse_async.end (result).to_array ();
                    } catch (IOError.CANCELLED e) {
                        return;
                    } catch (Error e) {
                        add_toast_string (e.message);
                    }
                    job.done = true;
                    add_finished_imports ();
                });
            }
            notify_property ("importing");
            on_items_changed ();
        }

        public void cancel_imports () {
            if (_imports.is_empty ()) return;
            _import_cancellable.cancel ();
            _import_cancellable = new Cancellable ();
            _imports.clear ();
            notify_property ("importing");
            on_items_changed ();
        }

        private void add_finished_imports () {
            var itemlist = new ItemList ();
            while (!_imports.is_empty () && _imports.peek_head ().done) {
                ImportJob job = _imports.pop_head ();
                if (job.items != null) itemlist.add_all (job.items);
            }
            notify_property ("importing");

            Item[] new_items = itemlist.to_array ();
            if (new_items.length == 0) {
                on_items_changed ();
                return;
            }
            data.add_items (new_items);
            add_downsample_toasts (new_items);
        }

        public void push_sidebar_page (Adw.NavigationPage page) {
            sidebar_navigation_view.push (page);
        }

        public void edit_item (Item item) {
            edit_page.load_item (item);
            push_sidebar_page (edit_page);
        }

        public void open_figure_settings (string? highlighted = null) {
            if (is_main_view) {
                figure_settings_page = new FigureSettingsPage (this);
                push_sidebar_page (figure_settings_page);
            }

            if (highlighted != null && sidebar_navigation_view.get_visible_page () == figure_settings_page) {
                figure_settings_page.focus_widget (highlighted);
            }
        }

        /**
         * Add a toast to the window.
         */
        public void add_toast (Adw.Toast toast) {
            toast_overlay.add_toast (toast);
        }

        /**
         * Add a toast to the window.
         *
         * The toast is created automatically with the given title.
         */
        public void add_toast_string (string title) {
            add_toast (new Adw.Toast (title));
        }

        public void add_downsample_toasts (Item[] items) {
            int downsampled_count = 0;
            string? last_item_name = null;
            Item[] data_items = data.get_items ();

            foreach (Item item in items) {
                if (!(item is DataItem) || !(item in data_items)) continue;
                if (!((DataItem) item).exceeds_downsample_threshold ()) continue;
                downsampled_count++;
                last_item_name = item.name;
            }

            if (downsampled_count == 1) {
                // Translators: Formatted with item name and data points respectively
                add_toast_string (
                    _("%s is drawn with reduced detail using %d points")
                        .printf (last_item_name, DOWNSAMPLE_THRESHOLD)
                );
            } else if (downsampled_count > 1) {
                add_toast_string (
                    ngettext (
                        "%d item is drawn with reduced detail using %d points",
                        "%d items are drawn with reduced detail using %d points",
                        downsampled_count
                    ).printf (downsampled_count, DOWNSAMPLE_THRESHOLD)
                );
            }
        }

        /**
         * Add a toast to the window.
         *
         * The toast is created automatically with the given title.
         * An action is automatically created, to open the containing folder
         * of file.
         */
        public void add_toast_string_with_file (string title, File file) {
            SimpleAction action = new SimpleAction ("open-file-location", null);
            action.activate.connect (() => {
                Tools.open_file_location (file);
            });
            add_action (action);
            add_toast (new Adw.Toast (title) {
                button_label = _("Open Location"),
                action_name = "win.open-file-location"
            });
        }

        /**
         * Add Toast with undo action.
         */
        public void add_undo_toast (string title) {
            add_toast (new Adw.Toast (title) {
                button_label = _("Undo"),
                action_name = "win.undo"
            });
        }

        public override bool close_request () {
            var application = (Application) application;

            if (_force_close) {
                cancel_imports ();
                application.on_main_window_closed (this);
                return false;
            }

            if (data.unsaved) {
                var dialog = (Adw.AlertDialog) Tools.build_dialog ("save_project_changes");
                dialog.response.connect ((d, response) => {
                    switch (response) {
                        case "discard": {
                            _force_close = true;
                            close ();
                            break;
                        }
                        case "save": {
                            Project.save.begin (this, false, (o, result) => {
                                if (Project.save.end (result)) {
                                    _force_close = true;
                                    close ();
                                }
                            });
                            break;
                        }
                    }
                });
                dialog.present (this);
                return true;
            }
            cancel_imports ();
            application.on_main_window_closed (this);
            return false;
        }

        public double get_operation_value (string name) throws MathError {
            Gtk.Entry entry;
            main_page.operations.get (name + "_entry", out entry);
            return evaluate_string (entry.get_text ());
        }
    }
}
