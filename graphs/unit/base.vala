// SPDX-License-Identifier: GPL-3.0-or-later
namespace Graphs {
    public class Unit : Object {
        private static Unit[] units;

        public string name { get; construct; }

        public Unit (string name = "") {
            Object (name: name);
        }

        public static Unit from_name (string name) {
            if (units == null) units = {new Unit (), new DateTimeUnit ()};
            foreach (Unit unit in units) {
                if (unit.name == name) return unit;
            }
            return units[0];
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
