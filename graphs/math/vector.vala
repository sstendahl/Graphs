// SPDX-License-Identifier: GPL-3.0-or-later
namespace Graphs {
    /**
     * Vector class serving as a wrapper around a continous double array.
     */
    public class Vector : Object {
        public double[] data;

        public uint length { get { return data.length; } }

        public Vector (owned double[] data) {
            this.data = (owned) data;
        }

        public Vector.arange (uint steps) {
            this.data = new double[steps];
            _arange (data);
        }

        public Vector.equidistant (uint steps, double start, double stop, Scale scale) {
            this.data = new double[steps];
            _fill_equidistant (data, start, stop, scale);
        }

        public Vector.empty (uint len = 0) {
            this.data = new double[len];
        }

        public Vector.from_variant (Variant variant) {
            size_t n = variant.n_children ();
            double[] data = new double[n];
            for (size_t i = 0; i < n; i++) {
                data[i] = variant.get_child_value (i).get_double ();
            }
            this.data = (owned) data;
        }

        public double[] steal () {
            return (owned) data;
        }

        public Variant to_variant () {
            return new Variant.from_bytes (new VariantType ("ad"), new Bytes ((uint8[]) data), true);
        }

        public Vector copy () {
            var result = new Vector.empty (length);
            Memory.copy (result.data, data, length * sizeof (double));
            return result;
        }

        // Instance methods

        public void add_constant (double c) {
            _add_constant (data, c);
        }

        public uint[] sorted_indices () {
            uint[] indices = new uint[length];

            for (uint i = 0; i < length; i++)
                indices[i] = i;

            qsort_with_data<uint> (
                indices,
                sizeof (uint),
                (a, b) => {
                    double da = data[a];
                    double db = data[b];
                    if (da < db) return -1;
                    if (da > db) return 1;
                    return 0;
                }
            );

            return (owned) indices;
        }

        public bool fill_equidistant (double start, double stop, Scale scale) {
           return _fill_equidistant (data, start, stop, scale);
        }

        public bool is_sorted () {
            for (uint i = 1; i < length; i++) {
                if (data[i] < data[i - 1])
                    return false;
            }
            return true;
        }

        public Gtk.Bitset mask_between (double min, double max) {
            var mask = new Gtk.Bitset.empty ();
            for (uint i = 0; i < length; i++) {
                if (data[i] >= min && data[i] <= max)
                    mask.add (i);
            }
            return (owned) mask;
        }

        public Vector masked (Gtk.Bitset mask, bool inverse = false) {
            uint n = inverse ? length - (uint) mask.get_size () : (uint) mask.get_size ();

            var result = new Vector.empty (n);
            uint j = 0;
            for (uint i = 0; i < length; i++) {
                if (mask.contains (i) != inverse)
                    result.data[j++] = data[i];
            }
            return (owned) result;
        }
        
        public double midrange () {
            double min, max;
            _minmax (data, false, out min, out max);
            return (min + max) / 2;
        }

        public bool minmax (out double min, out double max, bool ignore_zero = false) {
            return _minmax (data, ignore_zero, out min, out max);
        }

        public void multiply_constant (double c) {
            _multiply_constant (data, c);
        }

        public Vector reordered (uint[] indices) {
            var result = new Vector.empty (length);
            for (uint i = 0; i < length; i++)
                result.data[i] = data[indices[i]];
            return (owned) result;
        }

        public void set_constant (double c) {
            _set_constant (data, c);
        }

        public void set_masked (Gtk.Bitset mask, Vector v) {
            uint j = 0;
            for (uint i = 0; i < length; i++) {
                if (!mask.contains (i)) continue;
                data[i] = v.data[j++];
            }
        }

        // C Helpers

        [CCode (cname = "_vector_add_constant", cheader_filename = "math/vector.h")]
        private static extern void _add_constant (double[] data, double c);

        [CCode (cname = "_vector_arange", cheader_filename = "math/vector.h")]
        private static extern bool _arange (double[] data);

        [CCode (cname = "_vector_fill_equidistant", cheader_filename = "math/vector.h")]
        private static extern bool _fill_equidistant (double[] data, double start, double stop, Scale scale);

        [CCode (cname = "_vector_minmax", cheader_filename = "math/vector.h")]
        private static extern bool _minmax (double[] data, bool ignore_zero, out double min, out double max);

        [CCode (cname = "_vector_multiply_constant", cheader_filename = "math/vector.h")]
        private static extern void _multiply_constant (double[] data, double c);

        [CCode (cname = "_vector_set_constant", cheader_filename = "math/vector.h")]
        private static extern void _set_constant (double[] data, double c);
    }
}
