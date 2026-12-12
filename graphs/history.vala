// SPDX-License-Identifier: GPL-3.0-or-later
namespace Graphs {
    public enum ChangeType {
        ITEM_PROPERTY_CHANGED,
        ITEM_ADDED,
        ITEM_REMOVED,
        ITEMS_SWAPPED,
        FIGURE_SETTINGS_CHANGED
    }

    public errordomain SerializationError {
        INVALID;
    }

    private class History<T> {
        private const int HISTORY_SIZE = 100;

        private T[] _states = new T[HISTORY_SIZE];
        private int _current_state = 0;
        private int _oldest_state = 0;
        private int _newest_state = 0;

        public void clear (owned T initial) {
            _states[0] = (owned) initial;
            _current_state = 0;
            _oldest_state = 0;
            _newest_state = 0;
        }

        public void add (owned T state) {
            int next = (_current_state + 1) % HISTORY_SIZE;
            _states[next] = (owned) state;
            _current_state = next;
            _newest_state = next;

            if (next == _oldest_state)
                _oldest_state = (_oldest_state + 1) % HISTORY_SIZE;
        }

        public unowned T current () {
            return _states[_current_state];
        }

        public void forward () {
            _current_state = (_current_state + 1) % HISTORY_SIZE;
        }

        public void back () {
            _current_state = (_current_state - 1 + HISTORY_SIZE) % HISTORY_SIZE;
        }

        public bool can_forward () {
            return _current_state != _newest_state;
        }

        public bool can_back () {
            return _current_state != _oldest_state;
        }

        public T[] get_history (out int pos) {
            int n_states;
            if (_newest_state >= _oldest_state)
                n_states = _newest_state - _oldest_state + 1;
            else
                n_states = HISTORY_SIZE - _oldest_state + _newest_state + 1;

            var history = new T[n_states];

            int index = _oldest_state;
            for (int i = 0; i < n_states; i++) {
                history[i] = _states[index];
                index = (index + 1) % HISTORY_SIZE;
            }

            pos = ((_current_state - _oldest_state + HISTORY_SIZE) % HISTORY_SIZE) - n_states;
            return history;
        }

        public void set_history (int pos, owned T[] history) requires (history.length <= HISTORY_SIZE) {
            int n_states = history.length;
            for (int i = 0; i < n_states; i++) {
                _states[i] = (owned) history[i];
            }

            _oldest_state = 0;
            _newest_state = n_states - 1;
            _current_state = _newest_state + pos + 1;
        }
    }

    protected delegate uint ItemIndexFunction (Item item);
    protected delegate Item ItemFindFunction (uint index);

    public Item[]? items_from_copies (ItemCopy[] copies) {
        uint n = copies.length;
        Item[] items = new Item[n];

        for (uint i = 0; i < n; i++) {
            unowned var copy = copies[i];
            items[i] = copy.is_dependant () ? null : copy.instantiate (null);
        }

        for (uint i = 0; i < n; i++) {
            if (items[i] != null) continue;

            items[i] = copies[i].instantiate ((i) => items[i]);
        }

        return items;
    }

    public class ItemCopy {
        private delegate void DeserializeDependenciesFunction (HashTable<string, Value?> data, Variant variant) throws SerializationError;

        private unowned Type _type;
        private HashTable<string, Value?> _data = new HashTable<string, Value?> (str_hash, str_equal);

        public ItemCopy (Item item, ItemIndexFunction? callback) {
            _type = item.get_type ();
            foreach (var spec in item.get_class ().list_properties ()) {
                unowned string prop = spec.name;
                if (prop == "typename") continue;

                Value val = Value (spec.value_type);
                item.get_property (prop, ref val);
                _data.insert (prop, (owned) val);
            }

            if (callback != null)
                item.link_dependencies (_data, callback);
        }

        // static methods cannot be overridden, so fetch it in the same switch
        private static unowned Type item_type (string typename, out DeserializeDependenciesFunction callback) throws SerializationError {
            switch (typename) {
                case "DataItem":
                    callback = null;
                    return typeof (DataItem);
                case "GeneratedDataItem":
                    callback = null;
                    return typeof (GeneratedDataItem);
                case "EquationItem":
                    callback = null;
                    return typeof (EquationItem);
                case "TextItem":
                    callback = null;
                    return typeof (TextItem);
                case "MarkerItem":
                    callback = null;
                    return typeof (MarkerItem);
                case "VariableItem":
                    callback = null;
                    return typeof (VariableItem);
                case "FillItem":
                    callback = FillItem.deserialize_dependencies;
                    return typeof (FillItem);
                default:
                    throw new SerializationError.INVALID (_("Invalid Item Type."));
            }
        }

        public ItemCopy.deserialize (Variant variant) throws SerializationError {
            var typename = variant.lookup_value ("type", VariantType.STRING);
            if (typename == null) throw new SerializationError.INVALID (_("Invalid Item Type."));

            DeserializeDependenciesFunction callback;
            _type = item_type (typename.get_string (), out callback);
            var cls = (ObjectClass) _type.class_ref ();

            string prop;
            Variant val;

            var iter = variant.iterator ();
            while (iter.next ("{sv}", out prop, out val)) {
                var spec = cls.find_property (prop);
                if (spec == null) continue;
                _data.insert (prop, Tools.variant_to_value (val, spec.value_type));
            }

            if (callback != null)
                callback (_data, variant);
        }

        public Variant to_variant () {
            var builder = new VariantBuilder (new VariantType ("a{sv}"));

            _data.foreach ((prop, val) => {
                if (prop == "typename" || prop == "visible")
                    return;

                builder.add ("{sv}", prop, Tools.value_to_variant (val));
            });

            string typename = _type.name ().substring (6);
            builder.add ("{sv}", "type", new Variant.string (typename));

            return builder.end ();
        }

        public Item instantiate (ItemFindFunction? callback) {
            var cls = (ObjectClass) _type.class_ref ();
            var specs = cls.list_properties ();
            int n_props = specs.length - 2;
            var names = new string[n_props];
            var values = new Value[n_props];
            int i = 0;
            foreach (unowned var spec in specs) {
                string prop = spec.name;
                if (prop == "typename" || prop == "visible") continue;
                var val = _data.lookup (prop);
                if (val == null) continue;
                names[i] = prop;
                values[i] = val;
                i++;
            }
            if (i < n_props) {
                names.resize (i);
                values.resize (i);
            }
            var item = (Item) Object.new_with_properties (_type, names, values);
            if (callback != null)
                item.resolve_dependencies (_data, callback);
            return item;
        }

        public unowned Value get_value (ParamSpec spec) {
            return _data.lookup (spec.name);
        }

        public bool is_dependant () {
            return _type == typeof (FillItem);
        }
    }

    public class DataHistoryState {
        private Limits _limits;
        private DataHistoryChange[] _changes;

        public DataHistoryState (owned Limits limits, owned DataHistoryChange[] changes) {
            this._limits = (owned) limits;
            this._changes = (owned) changes;
        }

        public unowned Limits limits () {
            return _limits;
        }

        public unowned DataHistoryChange[] changes () {
            return _changes;
        }
    }

    public class ChangeBatch {
        private ManagedArray<DataHistoryChange> _batch = new ManagedArray<DataHistoryChange> ();

        public void property_changed (uint index, owned ParamSpec spec, owned Value old_value, owned Value new_value) {
            _batch.append (new DataHistoryPropertyChange (index, (owned) spec, (owned) old_value, (owned) new_value));
        }

        public void item_added (Item item, ItemIndexFunction callback) {
            _batch.append (new DataHistoryItemAdded (new ItemCopy (item, callback)));
        }

        public void item_removed (uint index, Item item, ItemIndexFunction callback) {
            _batch.append (new DataHistoryItemRemoved (new ItemCopy (item, callback), index));
        }

        public void items_swapped (uint index1, uint index2) {
            _batch.append (new DataHistoryItemsSwapped (index1, index2));
        }

        public void figure_settings_changed (owned ParamSpec spec, owned Value old_value, owned Value new_value) {
            _batch.append (new DataHistoryFigureSettingsChange ((owned) spec, (owned) old_value, (owned) new_value));
        }

        private class Entry {
            public int index;
            public DataHistoryChange change;

            public Entry (int index, DataHistoryChange change) {
                this.index = index;
                this.change = change;
            }
        }

        public DataHistoryChange[]? @get () {
            uint n = _batch.length;
            if (n == 0) return null;

            var collapsed = new HashTable<string, Entry> (str_hash, str_equal);
            var order = new ManagedArray<string> ((int) n);

            foreach (var change in _batch) {
                if (change is DataHistoryPropertyChange) {
                    unowned var property_change = (DataHistoryPropertyChange) change;
                    uint index = property_change.index ();
                    unowned var spec = property_change.spec ();
                    unowned var new_val = property_change.new_value ();

                    string key = "item:%d:%s".printf ((int) index, spec.name);

                    if (!collapsed.contains (key)) {
                        collapsed.insert (key, new Entry (order.length, change));
                        order.append (key);
                    } else {
                        unowned var first_old_entry = collapsed.lookup (key);
                        unowned var first_old_change = (DataHistoryPropertyChange) first_old_entry.change;
                        unowned var first_old_val = first_old_change.old_value ();

                        if (spec.values_cmp (first_old_val, new_val) == 0) {
                            collapsed.remove (key);
                            order.remove_at (first_old_entry.index);
                        } else {
                            first_old_entry.change = new DataHistoryPropertyChange (index, spec, first_old_val, new_val);

                        }
                    }
                } else if (change is DataHistoryFigureSettingsChange) {
                    unowned var figure_settings_change = (DataHistoryFigureSettingsChange) change;
                    unowned var spec = figure_settings_change.spec ();
                    unowned var new_val = figure_settings_change.new_value ();

                    string key = "figure:%s".printf (spec.name);

                    if (!collapsed.contains (key)) {
                        collapsed.insert (key, new Entry (order.length, change));
                        order.append (key);
                    } else {
                        unowned var first_old_entry = collapsed.lookup (key);
                        unowned var first_old_change = (DataHistoryFigureSettingsChange) first_old_entry.change;
                        unowned var first_old_val = first_old_change.old_value ();

                        if (spec.values_cmp (first_old_val, new_val) == 0) {
                            collapsed.remove (key);
                            order.remove_at (first_old_entry.index);
                        } else {
                            first_old_entry.change = new DataHistoryFigureSettingsChange (spec, first_old_val, new_val);
                        }
                    }
                } else return _batch.steal ();
            }

            n = order.length;
            if (n == 0) return null;
            DataHistoryChange[] result = new DataHistoryChange[n];
            for (int i = 0; i < n; i++) {
                result[i] = collapsed.lookup (order[i]).change;
            }
            return (owned) result;
        }

        public void clear () {
            _batch.clear ();
        }
    }

    public class DataHistoryChange {
    }

    public class DataHistoryPropertyChange : DataHistoryChange {
        private uint _index;
        private ParamSpec _spec;
        private Value _old_value;
        private Value _new_value;

        public DataHistoryPropertyChange (uint index, owned ParamSpec spec, owned Value old_value, owned Value new_value) {
            this._index = index;
            this._spec = (owned) spec;
            this._old_value = (owned) old_value;
            this._new_value = (owned) new_value;
        }

        // PyGObject does not expose GLib.Value API, so we need serialization helpers.
        public DataHistoryPropertyChange.deserialize (uint index, owned ParamSpec spec, owned Variant old_value, owned Variant new_value) {
            this._index = index;
            unowned var type = spec.value_type;
            this._spec = (owned) spec;
            this._old_value = Tools.variant_to_value (old_value, type);
            this._new_value = Tools.variant_to_value (new_value, type);
        }

        public uint index () {
            return _index;
        }

        public unowned ParamSpec spec () {
            return _spec;
        }

        public unowned Value old_value () {
            return _old_value;
        }

        public unowned Value new_value () {
            return _new_value;
        }

        public Variant old_variant () {
            return Tools.value_to_variant (_old_value);
        }

        public Variant new_variant () {
            return Tools.value_to_variant (_new_value);
        }
    }

    public class DataHistoryItemAdded : DataHistoryChange {
        private ItemCopy _item;

        public DataHistoryItemAdded (owned ItemCopy item) {
            this._item = (owned) item;
        }

        public unowned ItemCopy item () {
            return _item;
        }
    }

    public class DataHistoryItemRemoved : DataHistoryChange {
        private ItemCopy _item;
        private uint _index;

        public DataHistoryItemRemoved (owned ItemCopy item, uint index) {
            this._item = (owned) item;
            this._index = index;
        }

        public unowned ItemCopy item () {
            return _item;
        }

        public uint index () {
            return _index;
        }
    }

    public class DataHistoryItemsSwapped : DataHistoryChange {
        private uint _index1;
        private uint _index2;

        public DataHistoryItemsSwapped (uint index1, uint index2) {
            this._index1 = index1;
            this._index2 = index2;
        }

        public uint index1 () {
            return _index1;
        }

        public uint index2 () {
            return _index2;
        }
    }

    public class DataHistoryFigureSettingsChange : DataHistoryChange {
        private ParamSpec _spec;
        private Value _old_value;
        private Value _new_value;

        public DataHistoryFigureSettingsChange (owned ParamSpec spec, owned Value old_value, owned Value new_value) {
            this._spec = (owned) spec;
            this._old_value = (owned) old_value;
            this._new_value = (owned) new_value;
        }

        // PyGObject does not expose GLib.Value API, so we need serialization helpers.
        public DataHistoryFigureSettingsChange.deserialize (owned ParamSpec spec, owned Variant old_value, owned Variant new_value) {
            unowned var type = spec.value_type;
            this._spec = (owned) spec;
            this._old_value = Tools.variant_to_value (old_value, type);
            this._new_value = Tools.variant_to_value (new_value, type);
        }

        public unowned ParamSpec spec () {
            return _spec;
        }

        public unowned Value old_value () {
            return _old_value;
        }

        public unowned Value new_value () {
            return _new_value;
        }

        public Variant old_variant () {
            return Tools.value_to_variant (_old_value);
        }

        public Variant new_variant () {
            return Tools.value_to_variant (_new_value);
        }
    }
}
