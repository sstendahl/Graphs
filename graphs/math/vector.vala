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

        public new double @get (uint index) requires (index < length) {
            return data[index];
        }

        public new void @set (uint index, double val) requires (index < length) {
            data[index] = val;
        }

        // Instance methods

        public void add_constant (double c) {
            _add_constant (data, c);
        }

        public uint[] sorted_indices () {
            return _sorted_indices (data);
        }

        public bool fill_equidistant (double start, double stop, Scale scale) {
           return _fill_equidistant (data, start, stop, scale);
        }

        public bool is_sorted () {
            return _is_sorted (data);
        }

        public Gtk.Bitset mask_between (double min, double max) {
            var mask = new Gtk.Bitset.empty ();
            _mask_between (data, mask, min, max);
            return (owned) mask;
        }

        public Vector masked (Gtk.Bitset mask, bool inverse = false) {
            uint m_size = (uint) mask.get_size ();
            uint n = inverse ? length - m_size : m_size;
            var result = new Vector.empty (n);
            _masked (data, result.data, mask, inverse);
            return (owned) result;
        }

        public double mean () {
            return _sum (data) / length;
        }

        public double midrange () {
            double min, max;
            _minmax (data, false, out min, out max);
            return (min + max) / 2;
        }

        public bool minmax (out double min, out double max, bool ignore_zero = false) {
            return _minmax (data, ignore_zero, out min, out max);
        }

        public bool minmax_index (out double min_index, out double max_index, bool ignore_zero = false) {
            return _minmax_index (data, ignore_zero, out min_index, out max_index);
        }

        public void multiply_constant (double c) {
            _multiply_constant (data, c);
        }

        public Vector reordered (uint[] indices) requires (indices.length == length) {
            var result = new Vector.empty (length);
            _reordered (data, result.data, indices);
            return (owned) result;
        }

        public void set_constant (double c) {
            _set_constant (data, c);
        }

        public void set_masked (Gtk.Bitset mask, Vector v) requires (mask.get_size () == v.length) {
            if (mask.is_empty ()) return;
            return_if_fail (mask.get_maximum () < length);
            _set_masked (data, mask, v.data);
        }

        public double sum () {
            return _sum (data);
        }

        // C Helpers

        [CCode (cname = "_vector_add_constant", cheader_filename = "math/vector.h")]
        private static extern void _add_constant (double[] data, double c);

        [CCode (cname = "_vector_arange", cheader_filename = "math/vector.h")]
        private static extern bool _arange (double[] data);

        [CCode (cname = "_vector_fill_equidistant", cheader_filename = "math/vector.h")]
        private static extern bool _fill_equidistant (double[] data, double start, double stop, Scale scale);

        [CCode (cname = "_vector_is_sorted", cheader_filename = "math/vector.h")]
        private static extern bool _is_sorted (double[] data);

        [CCode (cname = "_vector_mask_between", cheader_filename = "math/vector.h")]
        private static extern void _mask_between (double[] data, Gtk.Bitset mask, double min, double max);

        [CCode (cname = "_vector_masked", cheader_filename = "math/vector.h")]
        private static extern void _masked (double[] data, [CCode (array_length = false)] double[] other_data, Gtk.Bitset mask, bool inverse);

        [CCode (cname = "_vector_minmax", cheader_filename = "math/vector.h")]
        private static extern bool _minmax (double[] data, bool ignore_zero, out double min, out double max);

        [CCode (cname = "_vector_minmax_index", cheader_filename = "math/vector.h")]
        private static extern bool _minmax_index (double[] data, bool ignore_zero, out uint min_index, out uint max_index);

        [CCode (cname = "_vector_multiply_constant", cheader_filename = "math/vector.h")]
        private static extern void _multiply_constant (double[] data, double c);

        [CCode (cname = "_vector_reordered", cheader_filename = "math/vector.h")]
        private static extern void _reordered (double[] data, [CCode (array_length = false)] double[] other_data, [CCode (array_length = false)] uint[] indices);

        [CCode (cname = "_vector_sorted_indices", cheader_filename = "math/vector.h")]
        private static extern uint[] _sorted_indices (double[] data);

        [CCode (cname = "_vector_set_constant", cheader_filename = "math/vector.h")]
        private static extern void _set_constant (double[] data, double c);

        [CCode (cname = "_vector_set_masked", cheader_filename = "math/vector.h")]
        private static extern void _set_masked (double[] data, Gtk.Bitset mask, [CCode (array_length = false)] double[] other_data);

        [CCode (cname = "_vector_sum", cheader_filename = "math/vector.h")]
        private static extern double _sum (double[] data);
    }
}
