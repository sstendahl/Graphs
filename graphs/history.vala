// SPDX-License-Identifier: GPL-3.0-or-later
namespace Graphs {
    public enum ChangeType {
        ITEM_PROPERTY_CHANGED,
        ITEM_ADDED,
        ITEM_REMOVED,
        ITEMS_SWAPPED,
        FIGURE_SETTINGS_CHANGED
    }

    public class DataHistoryState {
        private Limits _limits;
        private DataHistoryChange[] _changes;

        public DataHistoryState (Limits limits, owned DataHistoryChange[] changes) {
            this._limits = limits;
            this._changes = (owned) changes;
        }

        public unowned Limits limits () {
            return _limits;
        }

        public unowned DataHistoryChange[] changes () {
            return _changes;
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
        private Variant _item;

        public DataHistoryItemAdded (owned Variant item) {
            this._item = (owned) item;
        }

        public unowned Variant item () {
            return _item;
        }
    }

    public class DataHistoryItemRemoved : DataHistoryChange {
        private Variant _item;
        private uint _index;

        public DataHistoryItemRemoved (owned Variant item, uint index) {
            this._item = (owned) item;
            this._index = index;
        }

        public unowned Variant item () {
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
