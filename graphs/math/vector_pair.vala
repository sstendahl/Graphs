// SPDX-License-Identifier: GPL-3.0-or-later
namespace Graphs {
    /**
     * Vector pair class serving as a wrapper around two vectors.
     * Usually these are x and y data.
     */
    public class VectorPair : Object {
        public Vector a;
        public Vector b;

        private uint _length;
        public uint length { get { return _length; } }

        public VectorPair (Vector a, Vector b) requires (a.length == b.length) {
            this.a = a;
            this.b = b;
            _length = a.length;
        }

        public VectorPair.empty (uint len = 0) {
            this.a = new Vector.empty (len);
            this.b = new Vector.empty (len);
            _length = len;
        }

        public VectorPair copy () {
            return new VectorPair (a.copy (), b.copy ());
        }

        // Instance methods

        public extern VectorPair filter_nonfinite ();

        public Vector interpolate (Vector targets) {
            var result = new Vector.empty (targets.length);
            uint point_count = _length;

            if (point_count == 0) return result;

            uint[] indices = a.sorted_indices ();

            unowned var x_data = a.data;
            unowned var y_data = b.data;

            for (int i = 0; i < targets.length; i++) {
                double target = targets[i];

                uint first = indices[0];
                uint last = indices[point_count - 1];

                if (target <= x_data[first]) {
                    result[i] = y_data[first];
                    continue;
                }

                if (target >= x_data[last]) {
                    result[i] = y_data[last];
                    continue;
                }

                uint low = 0;
                uint high = point_count - 1;

                while (high - low > 1) {
                    uint mid = (low + high) / 2;

                    if (x_data[indices[mid]] <= target) {
                        low = mid;
                    } else {
                        high = mid;
                    }
                }

                uint lower = indices[low];
                uint upper = indices[high];

                double x_lower = x_data[lower];
                double x_upper = x_data[upper];
                double y_lower = y_data[lower];
                double y_upper = y_data[upper];

                double dx = x_upper - x_lower;

                result[i] = dx == 0
                    ? y_lower
                    : y_lower + (target - x_lower) / dx * (y_upper - y_lower);
            }
            return (owned) result;
        }

        public VectorPair masked (Gtk.Bitset mask, bool inverse = false) {
            return new VectorPair (a.masked (mask, inverse), b.masked (mask, inverse));
        }

        public void set_masked (Gtk.Bitset mask, VectorPair other) {
            a.set_masked (mask, other.a);
            b.set_masked (mask, other.b);
        }

        public VectorPair sorted (out uint[] indices) {
            indices = a.sorted_indices ();
            return new VectorPair (a.reordered (indices), b.reordered (indices));
        }
    }
}
