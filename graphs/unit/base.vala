// SPDX-License-Identifier: GPL-3.0-or-later
namespace Graphs {
    public class Unit : Object {
        private static Once<Unit> _default;
        private static Once<HashTable<string, Unit>> _units;

        public string name { get; construct; }

        public Unit (string name = "") {
            Object (name: name);
        }

        public static unowned Unit get_default () {
            return _default.once (() => { return new Unit (); });
        }

        public static unowned Unit from_name (string name) {
            unowned var units = _units.once (() => {
                var table = new HashTable<string, Unit> (str_hash, str_equal);
                table.insert ("", get_default ());
                table.insert (DateTimeUnit.NAME, DateTimeUnit.get_default ());
                return table;
            });
            return units.lookup (name) ?? get_default ();
        }

        public bool compatible (Unit other) {
            return name == other.name;
        }

        public virtual string format (double val) {
            return MathTools.prettyprint_double (val);
        }

        public virtual bool try_parse (string text, out double val) {
            return try_evaluate_string (text, out val);
        }
    }
}
