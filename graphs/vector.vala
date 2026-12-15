// SPDX-License-Identifier: GPL-3.0-or-later
namespace Graphs {
    /**
     * Vector class serving as a wrapper around a continous double array.
     */
    [Compact]
    public class Vector {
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
            this.data = data;
        }

        public double[] steal () {
            return (owned) data;
        }

        public Variant to_variant () {
            return Variant.new_fixed_array<double> (VariantType.DOUBLE, data, data.length);
        }

        public Bytes to_bytes () {
            return new Bytes ((uint8[]) data);
        }

        public Vector copy () {
            return new Vector (data);
        }

        // Instance methods

        public bool fill_equidistant (double start, double stop, Scale scale) {
           return _fill_equidistant (data, start, stop, scale);
        }

        public bool minmax (out double min, out double max, bool ignore_zero = false) {
            return _minmax (data, ignore_zero, out min, out max);
        }

        public void set_constant (double c) {
            _set_constant (data, c);
        }

        // C Helpers

        [CCode (cname = "_vector_fill_equidistant", cheader_filename = "vector.h")]
        private static extern bool _fill_equidistant (
            [CCode (array_length = true)]
            double[] data,
            double start,
            double stop,
            Scale scale
        );

        [CCode (cname = "_vector_minmax", cheader_filename = "vector.h")]
        private static extern bool _minmax (
            [CCode (array_length = true)]
            double[] data,
            bool ignore_zero,
            out double min,
            out double max
        );

        [CCode (cname = "_vector_set_constant", cheader_filename = "vector.h")]
        private static extern void _set_constant (
            [CCode (array_length = true)]
            double[] data,
            double c
        );

        [CCode (cname = "_vector_arange", cheader_filename = "vector.h")]
        private static extern bool _arange (
            [CCode (array_length = true)]
            double[] data
        );
    }
}
