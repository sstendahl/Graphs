// SPDX-License-Identifier: GPL-3.0-or-later
namespace Graphs {
    /**
     * Data class
     */
    public class Data : Object, ListModel, Gtk.SelectionModel {
        private const int HISTORY_SIZE = 100;

        public bool can_undo { get; private set; default = false; }
        public bool can_redo { get; private set; default = false; }
        public bool can_view_back { get; private set; default = false; }
        public bool can_view_forward { get; private set; default = false; }
        public File file { get; set; }
        [CCode (notify = false)]
        public bool unsaved { get; set; default = false; }
        public Gtk.SingleSelection style_selection_model { get; private set; }
        public StyleParameters selected_style_params { get; private set; }

        public string selected_stylename {
            get { return this.get_selected_style ().name; }
        }

        private FigureSettings _figure_settings;
        public FigureSettings figure_settings {
            get { return this._figure_settings; }
            private set {
                this._figure_settings = value;
                value.notify["custom-style"].connect (_on_custom_style);
                value.notify["use-custom-style"].connect (_on_use_custom_style);
                value.notify["hide-unselected"].connect (_on_hide_unselected);
                value.notify.connect (_on_figure_settings_change);
                _update_used_positions ();
                _on_use_custom_style.begin ();
            }
        }

        private bool[] _used_positions;
        private ManagedArray<Item> _items = new ManagedArray<Item> (8);
        private string[] _used_colors;
        private string[] _used_errbar_colors;
        private Settings _settings;
        private bool _notify_selection_changed = true;
        private bool _restoring = false;
        private Limits[] _view_history_states = new Limits[HISTORY_SIZE];
        private int _current_view_history_state = 0;
        private int _oldest_view_history_state = 0;
        private int _newest_view_history_state = 0;
        private DataHistoryState[] _data_history_states = new DataHistoryState[HISTORY_SIZE];
        private int _current_data_history_state = 0;
        private int _oldest_data_history_state = 0;
        private int _newest_data_history_state = 0;
        private ManagedArray<DataHistoryChange> _current_batch = new ManagedArray<DataHistoryChange> ();
        private StyleParameters old_selected_style_params;
        private HashTable<string, Value?>[] _data_copy;
        private HashTable <string, Variant> _figure_settings_copy;

        public signal void style_changed ();

        construct {
            items_changed.connect (_update_used_positions);
            this._settings = Application.get_settings_child ("figure");
            this.style_selection_model = new Gtk.SingleSelection (StyleManager.style_model);
            this.figure_settings = new FigureSettings (_settings);

            var style_manager = StyleManager.instance;
            style_manager.style_changed.connect (stylename => {
                if (!figure_settings.use_custom_style) return;
                if (figure_settings.custom_style == stylename) {
                    handle_style_change.begin ();
                }
            });
            style_manager.style_deleted.connect (stylename => {
                if (!figure_settings.use_custom_style) return;
                if (figure_settings.custom_style == stylename) {
                    figure_settings.use_custom_style = false;
                }
            });
            style_manager.style_renamed.connect ((old_name, new_name) => {
                if (figure_settings.custom_style == old_name) {
                    figure_settings.custom_style = new_name;
                }
            });

            Adw.StyleManager.get_default ().notify.connect (() => {
                if (!figure_settings.use_custom_style) {
                    handle_style_change.begin ();
                }
            });

            style_selection_model.selection_changed.connect (() => {
                Style style = get_selected_style ();
                // Don't trigger unnecessary reloads
                if (style.file == null) { // System Style
                    if (figure_settings.use_custom_style) {
                        figure_settings.use_custom_style = false;
                    }
                } else {
                    if (style.name != figure_settings.custom_style) {
                        figure_settings.custom_style = style.name;
                    }
                    if (!figure_settings.use_custom_style) {
                        figure_settings.use_custom_style = true;
                    }
                }
                reset_items.begin ();
            });

            _clear_history ();
            _set_data_copy ();
        }

        // Section ListModel
        // All required methods to implement the ListModel interface

        public Object? get_item (uint position) {
            return _items[(int) position];
        }

        public Type get_item_type () {
            return typeof (Item);
        }

        public uint get_n_items () {
            return _items.length;
        }

        public Item last () {
            return _items[_items.length - 1];
        }

        // End section ListModel

        // Section SelectionModel
        // All required methods to implement the SelectionModel interface

        private void clear_selection () {
            foreach (Item item in _items) {
                item.selected = false;
            }
        }

        public Gtk.Bitset get_selection_in_range (uint position, uint n_items) {
            var bitset = new Gtk.Bitset.empty ();
            for (int index = (int) position; index < position + n_items; index++) {
                if (_items[index].selected) bitset.add (index);
            }
            return bitset;
        }

        public bool is_selected (uint position) {
            return _items[(int) position].selected;
        }

        public bool select_all () {
            _notify_selection_changed = false;
            foreach (Item item in _items) {
                item.selected = true;
            }
            _notify_selection_changed = true;
            selection_changed.emit (0, _items.length);
            return true;
        }

        public bool select_item (uint position, bool unselect_rest) {
            if (unselect_rest) {
                _notify_selection_changed = false;
                clear_selection ();
                _items[(int) position].selected = true;
                _notify_selection_changed = true;
                selection_changed.emit (0, _items.length);
            } else {
                _items[(int) position].selected = true;
            }
            return true;
        }

        public bool select_range (uint position, uint n_items, bool unselect_rest) {
            _notify_selection_changed = false;
            if (unselect_rest) {
                clear_selection ();
                for (int index = (int) position; index < position + n_items; index++) {
                    _items[index].selected = true;
                }
                selection_changed.emit (0, _items.length);
            } else {
                for (int index = (int) position; index < position + n_items; index++) {
                     _items[index].selected = true;
                }
                selection_changed.emit (position, n_items);
            }
            _notify_selection_changed = true;
            return true;
        }

        public bool set_selection (Gtk.Bitset selection, Gtk.Bitset mask) {
            if (mask.is_empty ()) return true;
            _notify_selection_changed = false;
            for (int index = 0; index < _items.length; index++) {
                if (!mask.contains (index)) continue;
                _items[index].selected = selection.contains (index);
            }
            _notify_selection_changed = true;
            selection_changed.emit (0, _items.length);
            return true;
        }

        public bool unselect_all () {
            _notify_selection_changed = false;
            clear_selection ();
            _notify_selection_changed = true;
            selection_changed.emit (0, _items.length);
            return true;
        }

        public bool unselect_item (uint position) {
            _items[(int) position].selected = false;
            return true;
        }

        public bool unselect_range (uint position, uint n_items) {
            _notify_selection_changed = false;
            for (int index = (int) position; index < position + n_items; index++) {
                _items[index].selected = false;
            }
            _notify_selection_changed = true;
            selection_changed.emit (position, n_items);
            return true;
        }

        // End section SelectionModel

        // Section management

        public void clear () {
            uint n_items = get_n_items ();
            _disconnect_from_all_items ();
            _items = new ManagedArray<Item> (8);
            items_changed.emit (0, n_items, 0);
            this.can_undo = false;
            this.can_redo = false;
            this.can_view_back = false;
            this.can_view_forward = false;
            this.figure_settings = new FigureSettings (_settings);
            _clear_history ();
            this.file = null;
            this.unsaved = false;
            notify_property ("unsaved");
        }

        private void _update_used_positions () {
            if (_items.is_empty ()) {
                _used_positions = {true, false, true, false};
                return;
            }
            bool[] used_positions = {false, false, false, false};
            foreach (Item item in _items) {
                if (figure_settings.hide_unselected && !item.selected) continue;
                if (item is VariableItem) continue;
                used_positions[item.xposition] = true;
                used_positions[item.yposition + 2] = true;
            }
            _used_positions = (owned) used_positions;
        }

        private void _connect_to_item (Item item) {
            item.notify["selected"].connect (_on_item_selected);
            item.notify.connect (_on_item_change);
            item.notify["xposition"].connect (_on_item_position_change);
            item.notify["yposition"].connect (_on_item_position_change);
            if (item is VariableItem) {
                item.notify["value"].connect (_on_variable_value_change);
            } else if (item is EquationItem) {
                item.notify["equation"].connect (_on_equation_change);
            } else if (item is DataItem) {
                item.notify["plottype"].connect (optimize_limits);
                item.notify["baralign"].connect (optimize_limits);
            }
        }

        private void _disconnect_from_item (Item item) {
            item.notify["selected"].disconnect (_on_item_selected);
            item.notify.disconnect (_on_item_change);
            item.notify["xposition"].disconnect (_on_item_position_change);
            item.notify["yposition"].disconnect (_on_item_position_change);
            if (item is VariableItem) {
                item.notify["value"].disconnect (_on_variable_value_change);
                ((VariableItem) item).stop_animation ();
            } else if (item is EquationItem) {
                item.notify["equation"].disconnect (_on_equation_change);
            } else if (item is DataItem) {
                item.notify["plottype"].disconnect (optimize_limits);
                item.notify["baralign"].disconnect (optimize_limits);
            }
        }

        private void _disconnect_from_all_items () {
            foreach (Item item in _items) {
                _disconnect_from_item (item);
            }
        }

        private void _add_item (Item item) {
            _connect_to_item (item);
            _items.append (item);
            _update_variable_values ();
            items_changed.emit (_items.length - 1, 0, 1);
        }

        private void _insert_item (Item item, int index) {
            _connect_to_item (item);
            _items.insert (index, item);
            _update_variable_values ();
            items_changed.emit (index, 0, 1);
        }

        private void _remove_item (uint index) {
            _disconnect_from_item (_items[(int) index]);
            _items.remove_at ((int) index);
            items_changed.emit (index, 1, 0);
        }

        private bool is_default (string prop) {
            string figure_settings_value;
            figure_settings.get (prop, out figure_settings_value);
            return (figure_settings_value == _settings.get_string (prop));
        }

        private void append_used_color (string color) {
            if (color in _used_colors) return;
            unowned var color_cycle = selected_style_params.data.color_cycle;
            if (!(color in color_cycle)) return;
            _used_colors += color;
            if (_used_colors.length == color_cycle.length) _used_colors = {};
        }

        private void append_used_errbar_color (string color) {
            if (color in _used_errbar_colors) return;
            unowned var errorbar_cycle = selected_style_params.data.errorbar_cycle;
            if (!(color in errorbar_cycle)) return;
            _used_errbar_colors += color;
            if (_used_errbar_colors.length == errorbar_cycle.length) _used_errbar_colors = {};
        }

        public VariableItem? get_variable_item (string name) {
            foreach (Item item in _items) {
                if (!(item is VariableItem)) continue;
                var variable_item = (VariableItem) item;
                if (variable_item.variable == name) return variable_item;
            }
            return null;
        }

        private void _update_variable_values () {
            foreach (Item item in _items) {
                if (!(item is EquationItem)) continue;
                var equation_item = (EquationItem) item;
                foreach (unowned string name in equation_item.get_variables ()) {
                    VariableItem? variable_item = get_variable_item (name);
                    if (variable_item != null) {
                        equation_item.set_variable_value (name, variable_item.value);
                    }
                }
            }
        }

        private VariableItem[] _create_missing_variables (EquationItem equation_item, Item[] pending) {
            VariableItem[] created = {};
            foreach (unowned string name in equation_item.get_variables ()) {
                if (get_variable_item (name) != null) continue;

                bool is_pending = false;
                foreach (unowned Item item in pending) {
                    if (!(item is VariableItem) || ((VariableItem) item).variable != name) continue;
                    is_pending = true;
                    break;
                }
                if (is_pending) continue;

                created += new VariableItem (name, equation_item.get_variable_value (name));
            }
            return created;
        }

        private void _on_variable_value_change (Object object, ParamSpec spec) {
            var variable_item = (VariableItem) object;
            foreach (Item item in _items) {
                if (!(item is EquationItem)) continue;
                ((EquationItem) item).set_variable_value (variable_item.variable, variable_item.value);
            }
        }

        private VariableItem[] _get_unused_variables (GenericSet<unowned Item>? ignored = null) {
            VariableItem[] unused = {};
            foreach (Item item in _items) {
                if (!(item is VariableItem)) continue;
                if (ignored != null && ignored.contains (item)) continue;
                var variable_item = (VariableItem) item;
                bool used = false;
                foreach (Item other in _items) {
                    if (!(other is EquationItem)) continue;
                    if (ignored != null && ignored.contains (other)) continue;
                    if (((EquationItem) other).has_variable (variable_item.variable)) {
                        used = true;
                        break;
                    }
                }
                if (!used) unused += variable_item;
            }
            return unused;
        }

        private void _on_equation_change (Object object, ParamSpec spec) {
            var equation_item = (EquationItem) object;
            if (!_restoring) {
                foreach (VariableItem item in _create_missing_variables (equation_item, {})) {
                    _add_item (item);
                    _current_batch.append (new DataHistoryItemAdded (item.to_variant (index)));
                }
                foreach (VariableItem item in _get_unused_variables ()) {
                    uint index = (uint) _items.index (item);
                    _current_batch.append (new DataHistoryItemRemoved (item.to_variant (this.index), index));
                    _remove_item (index);
                }
            }
            _update_variable_values ();
        }

        /**
         * Add items to be managed.
         *
         * Respects settings in regards to handling duplicate names.
         * New Items with a x- or y-label change the figures current labels if
         * they are still the default. If they are already modified and do not
         * match the items label, they get moved to another axis.
         */
        public void add_items (Item[] items) {
            _used_colors = {};
            _used_errbar_colors = {};
            unowned var color_cycle = selected_style_params.data.color_cycle;
            unowned var errorbar_cycle = selected_style_params.data.errorbar_cycle;
            foreach (Item item in _items) {
                if (item.color in color_cycle) append_used_color (item.color);
                if (item is DataItem) {
                    unowned string errcolor = ((DataItem) item).errcolor;
                    if (errcolor in errorbar_cycle) append_used_errbar_color (errcolor);
                }
            }
            string[] used_names = get_names ();
            uint prev_size = _items.length;

            Item[] all_items = items;
            foreach (Item item in items) {
                if (!(item is EquationItem)) continue;
                foreach (VariableItem created in _create_missing_variables ((EquationItem) item, all_items)) {
                    all_items += created;
                }
            }

            foreach (Item item in all_items) {
                if (item is VariableItem) {
                    if (get_variable_item (((VariableItem) item).variable) != null) continue;
                    _items.append (item);
                    _connect_to_item (item);
                    _current_batch.append (new DataHistoryItemAdded (item.to_variant (index)));
                    continue;
                }

                _items.append (item);
                item.name = Tools.get_duplicate_string (item.name, used_names);
                used_names += item.name;
                if (item.color == "") {
                    foreach (unowned string color in color_cycle) {
                        if (!(color in _used_colors)) {
                            append_used_color (color);
                            item.color = color;
                            break;
                        }
                    }
                }
                if (item is DataItem) {
                    unowned string errcolor = ((DataItem) item).errcolor;
                    if (errcolor == "") {
                        foreach (unowned string color in errorbar_cycle) {
                            if (!(color in _used_errbar_colors)) {
                                append_used_errbar_color (color);
                                item.set ("errcolor", color);
                                break;
                            }
                        }
                    }
                }
                if (item.xlabel != "") {
                    var original_position = item.xposition;
                    if (original_position == XPosition.BOTTOM) {
                        if (is_default ("bottom-label") | is_empty ()) {
                            figure_settings.bottom_label = item.xlabel;
                        } else if (item.xlabel != figure_settings.bottom_label) {
                            item.xposition = XPosition.TOP;
                        }
                    }
                    if (item.xposition == XPosition.TOP) {
                        if (is_default ("top-label")) {
                            figure_settings.top_label = item.xlabel;
                        } else if (item.xlabel != figure_settings.top_label) {
                            item.xposition = original_position;
                        }
                    }
                }
                if (item.ylabel != "") {
                    var original_position = item.yposition;
                    if (original_position == YPosition.LEFT) {
                        if (is_default ("left-label") | is_empty ()) {
                            figure_settings.left_label = item.ylabel;
                        } else if (item.ylabel != figure_settings.left_label) {
                            item.yposition = YPosition.RIGHT;
                        }
                    }
                    if (item.yposition == YPosition.RIGHT) {
                        if (is_default ("right-label")) {
                            figure_settings.right_label = item.ylabel;
                        } else if (item.ylabel != figure_settings.right_label) {
                            item.yposition = original_position;
                        }
                    }
                }
                item.visible = !figure_settings.hide_unselected || item.selected;
                _connect_to_item (item);
                _current_batch.append (new DataHistoryItemAdded (item.to_variant (index)));
            }
            _update_variable_values ();
            items_changed.emit (prev_size, 0, _items.length - prev_size);
            optimize_limits ();
            add_history_state ();
        }

        public void set_items (owned Item[] items) {
            uint removed = _items.length;
            _disconnect_from_all_items ();
            foreach (Item item in items) {
                _connect_to_item (item);
            }
            _items = new ManagedArray<Item>.take ((owned) items);
            _update_variable_values ();
            _update_visibility ();
            _update_used_positions ();
            items_changed.emit (0, removed, _items.length);
            _set_data_copy ();
        }

        public void delete_items (Item[] items) {
            var seen = new GenericSet<unowned Item> (direct_hash, direct_equal);
            var to_remove = new ManagedArray<Item> (items.length);
            to_remove.append_all (items);
            for (int i = 0; i < to_remove.length; i++) {
                Item item = to_remove[i];
                if (seen.contains (item)) continue;
                seen.add (item);
                foreach (Item dependent in item.get_dependents ()) {
                    to_remove.append (dependent);
                }
            }

            foreach (VariableItem item in _get_unused_variables (seen)) {
                to_remove.append (item);
            }

            foreach (Item item in to_remove) {
                int position = _items.index (item);
                if (position < 0) continue;
                uint index = (uint) position;
                _current_batch.append (new DataHistoryItemRemoved (item.to_variant (this.index), index));
                _remove_item (index);

                string axis_label;
                string prop;

                prop = item.xposition.friendly_string () + "-label";
                figure_settings.get (prop, out axis_label);
                if (item.xlabel != "" && item.xlabel == axis_label
                    && !label_in_use (true, item.xposition, axis_label)) {
                    figure_settings.set (prop, _settings.get_string (prop));
                }

                prop = item.yposition.friendly_string () + "-label";
                figure_settings.get (prop, out axis_label);
                if (item.ylabel != "" && item.ylabel == axis_label
                    && !label_in_use (false, item.yposition, axis_label)) {
                    figure_settings.set (prop, _settings.get_string (prop));
                }
            }
            add_history_state ();
        }

        private bool label_in_use (bool x_axis, int position, string label) {
            foreach (Item item in _items) {
                if (x_axis) {
                    if (item.xposition == position && item.xlabel == label) return true;
                } else {
                    if (item.yposition == position && item.ylabel == label) return true;
                }
            }
            return false;
        }

        // End section management

        // Section style

        private async void handle_style_change () {
            notify_property ("selected_stylename");
            yield update_selected_style ();
            style_changed.emit ();
        }

        private async void update_selected_style () {
            old_selected_style_params = selected_style_params;
            StyleParameters system_params = StyleManager.get_system_style_params ();

            if (figure_settings.use_custom_style) {
                Style style = get_selected_style ();

                StyleParameters validate = style.mutable ? system_params : null;
                StyleParameters parameters = StyleManager.get_style_params (style.file, validate);

                if (parameters != null) {
                    selected_style_params = parameters;
                    return;
                }

                unowned string error_msg = _("Could not parse style %s, defaulting to system style");
                warning (error_msg.printf (figure_settings.custom_style));
                figure_settings.use_custom_style = false;
            }

            selected_style_params = system_params;
        }

        private Style get_selected_style () {
            return (Style) style_selection_model.get_selected_item ();
        }

        // End section style

        // Section Vala iterator

        public ManagedArrayIterator<Item> iterator () {
            return _items.iterator ();
        }

        public void @foreach (Func<Item> func) {
            _items.@foreach (func);
        }

        // End section Vala iterator

        // Section misc

        public bool is_empty () {
            return _items.is_empty ();
        }

        public Item[] get_items () {
            return _items.peek ();
        }

        public string[] get_names () {
            string[] names = new string[_items.length];
            for (int index = 0; index < _items.length; index++) {
                names[index] = _items[index].name;
            }
            return names;
        }

        public uint index (Item item) {
            return (uint) _items.index (item);
        }

        public unowned bool[] get_used_positions () {
            return _used_positions;
        }

        public void change_position (uint index1, uint index2) {
            if (index1 == index2) return;
            _items.move_to ((int) index1, (int) index2);
            uint position = uint.min (index1, index2);
            uint changed = uint.max (index1, index2) - position + 1;
            items_changed.emit (position, changed, changed);
            _current_batch.append (new DataHistoryItemsSwapped (index1, index2));
        }

        [Compact]
        private class AxisInfo {
            public unowned string direction;
            public bool used;
            public bool min_locked;
            public bool max_locked;
            public double min_value;
            public double max_value;
            public double lower_bound;
            public double upper_bound;
            public Scale scale;
            public double[] xdata;

            public AxisInfo.for_direction (FigureSettings figure_settings, string direction) {
                this.direction = direction;
                used = false;
                figure_settings.get ("min_" + direction, out min_value);
                figure_settings.get ("max_" + direction, out max_value);
                figure_settings.get (direction + "_scale", out scale);
                figure_settings.get ("lock_min_" + direction, out min_locked);
                figure_settings.get ("lock_max_" + direction, out max_locked);
                xdata = null;

                lower_bound = min_locked ? min_value : -double.INFINITY;
                upper_bound = max_locked ? max_value : double.INFINITY;
                if (lower_bound > upper_bound) { // Inverted axis
                    double temp = lower_bound;
                    lower_bound = upper_bound;
                    upper_bound = temp;
                }
            }

            public bool any_locked () {
                return min_locked || max_locked;
            }

            public bool fully_locked () {
                return min_locked && max_locked;
            }

            public bool within_locks (double value) {
                return value >= lower_bound && value <= upper_bound;
            }

            public void update_min_max (double[] data) {
                if (fully_locked ()) return;

                double min_value, max_value;

                if (!CUtilities.array_minmax (data, scale.is_nonzero (), out min_value, out max_value)) return;

                if (used) {
                    if (!min_locked) this.min_value = double.min (this.min_value, min_value);
                    if (!max_locked) this.max_value = double.max (this.max_value, max_value);
                } else {
                    if (!min_locked) this.min_value = min_value;
                    if (!max_locked) this.max_value = max_value;
                    used = true;
                }
            }

            public void update_bar_edges (double[] data, DataBarAlign align) {
                double min = double.INFINITY, next_min = double.INFINITY;
                double max = -double.INFINITY, next_max = -double.INFINITY;
                foreach (double val in data) {
                    if (!val.is_finite ()) continue;
                    if (val < min) {
                        next_min = min;
                        min = val;
                    } else if (val > min && val < next_min) {
                        next_min = val;
                    }
                    if (val > max) {
                        next_max = max;
                        max = val;
                    } else if (val < max && val > next_max) {
                        next_max = val;
                    }
                }
                if (!next_min.is_finite ()) return;

                double before = 0.5;
                if (align == LEFT_EDGE) before = 0;
                else if (align == RIGHT_EDGE) before = 1;

                update_min_max ({
                    get_value_at_fraction (-before, min, next_min, scale),
                    get_value_at_fraction (before - 1, max, next_max, scale)
                });
            }

            public unowned double[] get_xdata () {
                if (xdata == null) {
                    xdata = new double[5000];
                    CUtilities.create_equidistant_data (min_value, max_value, scale, xdata);
                }

                return xdata;
            }
        }

        /**
         * Get the data points that lie within the locked limits of either axis.
         */
        private static void filter_locked (
            AxisInfo xaxis, AxisInfo yaxis, double[] xdata, double[] ydata,
            out double[] x_visible, out double[] y_visible
        ) {
            int length = int.min (xdata.length, ydata.length);
            x_visible = new double[length];
            y_visible = new double[length];
            int n = 0;
            for (int i = 0; i < length; i++) {
                if (!xaxis.within_locks (xdata[i]) || !yaxis.within_locks (ydata[i])) continue;
                x_visible[n] = xdata[i];
                y_visible[n++] = ydata[i];
            }
            x_visible.resize (n);
            y_visible.resize (n);
        }

        public void optimize_limits () {
            var figure_settings = this.figure_settings;
            bool hide_unselected = figure_settings.hide_unselected;

            AxisInfo[] axes = {
                new AxisInfo.for_direction (figure_settings, "bottom"),
                new AxisInfo.for_direction (figure_settings, "left"),
                new AxisInfo.for_direction (figure_settings, "top"),
                new AxisInfo.for_direction (figure_settings, "right"),
            };

            var equation_items = new ManagedArray<EquationItem> (_items.length);

            foreach (Item item in _items) {
                if (!item.selected && hide_unselected) continue;

                if (item is EquationItem) {
                    equation_items.append ((EquationItem) item);
                    continue;
                }

                if (!(item is DataItem)) continue;
                var data_item = (DataItem) item;

                unowned AxisInfo xaxis = axes[item.xposition * 2];
                unowned AxisInfo yaxis = axes[item.yposition * 2 + 1];

                unowned double[] xdata = data_item.get_xdata ();
                unowned double[] ydata = data_item.get_ydata ();
                double[] x_visible, y_visible;
                if (xaxis.any_locked () || yaxis.any_locked ()) {
                    // Only optimize for the data within the locked limits
                    filter_locked (xaxis, yaxis, xdata, ydata, out x_visible, out y_visible);
                    xdata = x_visible;
                    ydata = y_visible;
                }
                xaxis.update_min_max (xdata);
                yaxis.update_min_max (ydata);

                if (data_item.plottype == BARS) {
                    xaxis.update_bar_edges (xdata, data_item.baralign);
                }
                if (data_item.plottype == BARS || data_item.plottype == STEMS) {
                    yaxis.update_min_max ({0});
                }
            }

            foreach (EquationItem item in equation_items) {
                unowned AxisInfo xaxis = axes[item.xposition * 2];
                unowned AxisInfo yaxis = axes[item.yposition * 2 + 1];

                if (yaxis.fully_locked ()) continue;
                if (PythonHelper.has_singularities (item, xaxis.min_value, xaxis.max_value)) continue;

                unowned double[] xdata = xaxis.get_xdata ();
                double[] ydata = item.get_program ().eval (xdata);

                yaxis.update_min_max (ydata);
            }

            for (int i = 0; i < axes.length; i++) {
                unowned AxisInfo axis = axes[i];
                if (!axis.used) continue;

                // 0.05 padding on y-axis, 0.015 padding on x-axis
                double padding_factor = i % 2 == 0 ? 0.015 : 0.05;

                double min_all = axis.min_value;
                double max_all = axis.max_value;

                if (axis.scale.is_logarithmic ()) {
                    double log_min = min_all > 0 ? Math.log10 (min_all) : 0;
                    double log_max = max_all > 0 ? Math.log10 (max_all) : 0;
                    double log_span = log_max - log_min;

                    min_all = Math.pow (10, log_min - padding_factor * log_span);
                    max_all = Math.pow (10, log_max + padding_factor * log_span);
                } else {
                    double span = max_all - min_all;

                    max_all += padding_factor * span;

                    // For inverse scale, calculate padding using a factor
                    if (axis.scale == Scale.INVERSE) {
                        min_all *= 0.99;
                    } else {
                        min_all -= padding_factor * span;
                    }
                }

                // Locked limits stay, unless the data lies beyond them and
                // the axis would flip
                if (axis.any_locked ()) {
                    if (axis.min_locked) min_all = axis.min_value;
                    if (axis.max_locked) max_all = axis.max_value;
                    if (min_all >= max_all) continue;
                }

                unowned string direction = axis.direction;
                if (!axis.min_locked) figure_settings.set ("min_" + direction, min_all);
                if (!axis.max_locked) figure_settings.set ("max_" + direction, max_all);
            }

            add_view_history_state ();
        }

        // End section misc

        // Section history

        private void _clear_history () {
            var limits = figure_settings.get_limits ();

            _view_history_states[0] = limits;
            _current_view_history_state = 0;
            _oldest_view_history_state = 0;
            _newest_view_history_state = 0;

            _data_history_states[0] = new DataHistoryState (limits, {});
            _current_data_history_state = 0;
            _oldest_data_history_state = 0;
            _newest_data_history_state = 0;

            _current_batch.clear ();
        }

        private void _set_data_copy () {
            int n_items = _items.length;
            _data_copy = new HashTable<string, Value>[n_items];

            for (int i = 0; i < n_items; i++) {
                var item_copy = new HashTable<string, Value?> (str_hash, str_equal);
                var item = _items[i];

                foreach (var spec in item.get_class ().list_properties ()) {
                    unowned string prop = spec.name;
                    if (prop == "typename" || prop == "visible")
                        continue;

                    Value val = Value (spec.value_type);
                    item.get_property (prop, ref val);
                    item_copy.set (prop, val);
                }

                _data_copy[i] = item_copy;
            }

            _figure_settings_copy = new HashTable<string, Variant> (str_hash, str_equal);
            foreach (var spec in _figure_settings.get_class ().list_properties ()) {
                Value val = Value (spec.value_type);
                _figure_settings.get_property (spec.name, ref val);
                _figure_settings_copy.set (spec.name, Tools.value_to_variant (val));
            }
        }

        public void add_history_state () {
            var change = new DataHistoryState (figure_settings.get_limits (), _current_batch.steal ());

            int next = (_current_data_history_state + 1) % HISTORY_SIZE;
            _data_history_states[next] = change;
            _current_data_history_state = next;
            _newest_data_history_state = next;

            if (next == _oldest_data_history_state)
                _oldest_data_history_state = (_oldest_data_history_state + 1) % HISTORY_SIZE;

            _set_data_copy ();
            _current_batch.clear ();
            this.can_undo = true;
            this.can_redo = false;
            this.unsaved = true;
            notify_property ("unsaved");
        }

        public void undo () {
            if (!can_undo) return;
            _restoring = true;

            unowned var changes = _data_history_states[_current_data_history_state].changes ();
            _current_data_history_state = (_current_data_history_state - 1 + HISTORY_SIZE) % HISTORY_SIZE;
            unowned var limits = _data_history_states[_current_data_history_state].limits ();

            var selected = new Gtk.Bitset.empty ();
            var mask = new Gtk.Bitset.empty ();

            for (int i = changes.length; i > 0; i--) {
                unowned var change = changes[i - 1];

                if (change is DataHistoryPropertyChange) {
                    unowned var property_change = (DataHistoryPropertyChange) change;
                    uint index = property_change.index ();
                    unowned string prop = property_change.prop ();
                    unowned Variant val = property_change.old_value ();
                    if (prop == "selected") {
                        mask.add (index);
                        if (val.get_boolean ()) selected.add (index);
                    } else {
                        Tools.deserialize_property (get_item (index), prop, val);
                    }
                } else if (change is DataHistoryItemAdded) {
                    _remove_item (_items.length - 1);
                } else if (change is DataHistoryItemRemoved) {
                    unowned var item_removed = (DataHistoryItemRemoved) change;
                    uint index = item_removed.index ();
                    var item = item_from_variant (item_removed.item (), (i) => {
                        var j = i;
                        if (i > index) j--;
                        return (Item) get_item (j);
                    });
                    _insert_item (item, (int) index);
                } else if (change is DataHistoryItemsSwapped) {
                    unowned var items_swapped = (DataHistoryItemsSwapped) change;
                    change_position (items_swapped.index2 (), items_swapped.index1 ());
                } else if (change is DataHistoryFigureSettingsChange) {
                    unowned var figure_settings_change = (DataHistoryFigureSettingsChange) change;
                    Tools.deserialize_property (figure_settings, figure_settings_change.prop (), figure_settings_change.old_value ());
                }
            }

            set_selection (selected, mask);
            figure_settings.set_limits (limits);
            _set_data_copy ();
            _current_batch.clear ();
            _restoring = false;

            this.can_undo = _current_data_history_state != _oldest_data_history_state;
            this.can_redo = true;
            add_view_history_state ();
        }

        public void redo () {
            if (!can_redo) return;
            _restoring = true;

            _current_data_history_state = (_current_data_history_state + 1) % HISTORY_SIZE;
            unowned var state = _data_history_states[_current_data_history_state];

            var selected = new Gtk.Bitset.empty ();
            var mask = new Gtk.Bitset.empty ();

            foreach (unowned var change in state.changes ()) {
                if (change is DataHistoryPropertyChange) {
                    unowned var property_change = (DataHistoryPropertyChange) change;
                    uint index = property_change.index ();
                    unowned string prop = property_change.prop ();
                    unowned Variant val = property_change.new_value ();
                    if (prop == "selected") {
                        mask.add (index);
                        if (val.get_boolean ()) selected.add (index);
                    } else {
                        Tools.deserialize_property (get_item (index), prop, val);
                    }
                } else if (change is DataHistoryItemAdded) {
                    unowned var item_added = (DataHistoryItemAdded) change;
                    _add_item (item_from_variant (item_added.item (), (i) => {
                        return (Item) get_item (i);
                    }));
                } else if (change is DataHistoryItemRemoved) {
                    unowned var item_removed = (DataHistoryItemRemoved) change;
                    _remove_item (item_removed.index ());
                } else if (change is DataHistoryItemsSwapped) {
                    unowned var items_swapped = (DataHistoryItemsSwapped) change;
                    change_position (items_swapped.index1 (), items_swapped.index2 ());
                } else if (change is DataHistoryFigureSettingsChange) {
                    unowned var figure_settings_change = (DataHistoryFigureSettingsChange) change;
                    Tools.deserialize_property (figure_settings, figure_settings_change.prop (), figure_settings_change.new_value ());
                }
            }

            set_selection (selected, mask);
            figure_settings.set_limits (state.limits ());
            _set_data_copy ();
            _current_batch.clear ();
            _restoring = false;

            this.can_undo = true;
            this.can_redo = _current_data_history_state != _newest_data_history_state;
            add_view_history_state ();
        }

        public void add_view_history_state () {
            var limits = figure_settings.get_limits ();
            var last = _view_history_states[_current_view_history_state];
            if (MathTools.all_close (limits.values (), last.values ())) return;

            int next = (_current_view_history_state + 1) % HISTORY_SIZE;
            _view_history_states[next] = limits;
            _current_view_history_state = next;
            _newest_view_history_state = next;

            if (next == _oldest_view_history_state)
                _oldest_view_history_state = (_oldest_view_history_state + 1) % HISTORY_SIZE;

            this.can_view_back = true;
            this.can_view_forward = false;
            this.unsaved = true;
            notify_property ("unsaved");
        }

        public void view_back () {
            if (!can_view_back) return;
            _current_view_history_state = (_current_view_history_state - 1 + HISTORY_SIZE) % HISTORY_SIZE;
            figure_settings.set_limits (_view_history_states[_current_view_history_state]);

            this.can_view_back = _current_view_history_state != _oldest_view_history_state;
            this.can_view_forward = true;
        }

        public void view_forward () {
            if (!can_view_forward) return;
            _current_view_history_state = (_current_view_history_state + 1) % HISTORY_SIZE;
            figure_settings.set_limits (_view_history_states[_current_view_history_state]);

            this.can_view_back = true;
            this.can_view_forward = _current_view_history_state != _newest_view_history_state;
        }

        private int get_data_history (out DataHistoryState[] history) {
            int n_states;
            if (_newest_data_history_state >= _oldest_data_history_state)
                n_states = _newest_data_history_state - _oldest_data_history_state + 1;
            else
                n_states = HISTORY_SIZE - _oldest_data_history_state + _newest_data_history_state + 1;

            history = new DataHistoryState[n_states];

            int index = _oldest_data_history_state;
            for (int i = 0; i < n_states; i++) {
                history[i] = _data_history_states[index];
                index = (index + 1) % HISTORY_SIZE;
            }

            return ((_current_data_history_state - _oldest_data_history_state + HISTORY_SIZE) % HISTORY_SIZE) - n_states;
        }

        private void set_data_history (int pos, owned DataHistoryState[] history)
            requires (history.length <= HISTORY_SIZE) {
            int n_states = history.length;
            for (int i = 0; i < n_states; i++) {
                _data_history_states[i] = history[i];
            }

            _oldest_data_history_state = 0;
            _newest_data_history_state = n_states - 1;
            _current_data_history_state = _newest_data_history_state + pos + 1;

            this.can_undo = pos.abs () < n_states;
            this.can_redo = pos < -1;
        }

        private int get_view_history (out Limits[] history) {
            int n_states;
            if (_newest_view_history_state >= _oldest_view_history_state)
                n_states = _newest_view_history_state - _oldest_view_history_state + 1;
            else
                n_states = HISTORY_SIZE - _oldest_view_history_state + _newest_view_history_state + 1;

            history = new Limits[n_states];

            int index = _oldest_view_history_state;
            for (int i = 0; i < n_states; i++) {
                history[i] = _view_history_states[index];
                index = (index + 1) % HISTORY_SIZE;
            }

            return ((_current_view_history_state - _oldest_view_history_state + HISTORY_SIZE) % HISTORY_SIZE) - n_states;
        }

        private void set_view_history (int pos, owned Limits[] history)
            requires (history.length <= HISTORY_SIZE) {
            int n_states = history.length;
            for (int i = 0; i < n_states; i++) {
                _view_history_states[i] = history[i];
            }

            _oldest_view_history_state = 0;
            _newest_view_history_state = n_states - 1;
            _current_view_history_state = _newest_view_history_state + pos + 1;

            this.can_view_back = pos.abs () < n_states;
            this.can_view_forward = pos < -1;
        }

        // End section history

        // Section save & load

        private Project get_project () {
            DataHistoryState[] data_history;
            Limits[] view_history;

            int data_history_pos = get_data_history (out data_history);
            int view_history_pos = get_view_history (out view_history);

            return new Project (
                figure_settings,
                get_items (),
                data_history,
                data_history_pos,
                view_history,
                view_history_pos
            );
        }

        public void save () {
            PythonHelper.save_project (file, get_project ());
            this.unsaved = false;
            notify_property ("unsaved");
        }

        private void load_project (Project project) {
            figure_settings = project.figure_settings ();
            set_items (project.items ());
            set_data_history (project.data_history_pos (), project.data_history_states ());
            set_view_history (project.view_history_pos (), project.view_history_states ());
        }

        public void load (File file, ProjectParseFlags flags = ProjectParseFlags.NONE) throws ProjectParseError {
            load_project (PythonHelper.load_project (file, flags));
        }

        // End section save & load

        // Section listeners

        private void _on_item_change (Object object, ParamSpec spec) {
            if (spec.name == "visible") return;

            var item = (Item) object;
            unowned string prop = spec.name;
            uint i = index (item);

            Value old_val = _data_copy[i].lookup (prop);
            Value new_val = Value (spec.value_type);
            item.get_property (prop, ref new_val);

            _current_batch.append (new DataHistoryPropertyChange (
                i,
                prop,
                Tools.value_to_variant (old_val),
                Tools.value_to_variant (new_val)
            ));
        }

        private void _on_item_selected (Object object, ParamSpec spec) {
            var item = (Item) object;

            if (_notify_selection_changed)
                selection_changed.emit (index (item), 1);

            item.visible = !figure_settings.hide_unselected || item.selected;
        }

        private void _on_figure_settings_change (Object settings, ParamSpec spec) {
            var prop = spec.name;
            if (prop == "min-selected" || prop == "max-selected") return;
            if (prop in LIMIT_NAMES) return;

            Value val = Value (spec.value_type);
            figure_settings.get_property (prop, ref val);
            var new_value = Tools.value_to_variant (val);
            var old_value = _figure_settings_copy.get (prop);

            _current_batch.append (new DataHistoryFigureSettingsChange (prop, old_value, new_value));
        }

        private void _update_visibility () {
            bool hide = figure_settings.hide_unselected;
            foreach (Item item in _items) {
                item.visible = !hide || item.selected;
            }
        }

        private void _on_hide_unselected () {
            _update_visibility ();
            _update_used_positions ();
        }

        private void _on_item_position_change () {
            optimize_limits ();
            _update_used_positions ();
            items_changed.emit (0, 0, 0);
        }

        private async void _on_use_custom_style () {
            if (figure_settings.use_custom_style) {
                yield _on_custom_style ();
            } else {
                style_selection_model.set_selected (0);
                yield handle_style_change ();
            }
        }

        private async void _on_custom_style () {
            if (!figure_settings.use_custom_style) return;
            var style_model = style_selection_model.get_model ();
            for (uint i = 1; i < style_model.get_n_items (); i++) {
                Style style = (Style) style_model.get_item (i);
                if (style.name == figure_settings.custom_style) {
                    style_selection_model.set_selected (i);
                    yield handle_style_change ();
                    return;
                }
            }
            unowned string error_msg = _("Could not find style %s, defaulting to system style");
            warning (error_msg.printf (figure_settings.custom_style));
            figure_settings.use_custom_style = false;
        }

        private async void reset_items () {
            if (old_selected_style_params == null) return;
            var old_cycle = old_selected_style_params.data.color_cycle;
            var new_cycle = selected_style_params.data.color_cycle;
            var old_err_cycle = old_selected_style_params.data.errorbar_cycle;
            var new_err_cycle = selected_style_params.data.errorbar_cycle;

            uint count = 0;
            uint errbar_count = 0;

            foreach (var item in _items) {
                item.reset (old_selected_style_params, selected_style_params);

                if (!(item is DataItem || item is EquationItem)) continue;
                if (!(item.color in old_cycle)) continue;

                item.color = new_cycle[count++ % new_cycle.length];

                if (!(item is DataItem)) continue;
                var data_item = (DataItem) item;
                if (!data_item.has_xerr () && !data_item.has_yerr ()) continue;
                if (!(data_item.errcolor in old_err_cycle)) continue;

                data_item.errcolor = new_err_cycle[errbar_count++ % new_err_cycle.length];
            }
        }

        // End section listeners
    }
}
