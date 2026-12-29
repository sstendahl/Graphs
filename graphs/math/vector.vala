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
            set_aranged ();
        }

        public Vector.equidistant (uint steps, double start, double stop, Scale scale) {
            this.data = new double[steps];
            fill_equidistant (start, stop, scale);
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

        public extern void add_constant (double c);

        public extern bool fill_equidistant (double start, double stop, Scale scale);

        public extern bool is_sorted ();

        public extern Gtk.Bitset mask_between (double min, double max);

        public extern Vector masked (Gtk.Bitset mask, bool inverse = false);

        public double mean () {
            return sum () / length;
        }

        public extern double median ();

        public double midrange () {
            double min, max;
            minmax (out min, out max);
            return (min + max) / 2;
        }

        public extern bool minmax (out double min, out double max, bool ignore_zero = false);

        public extern bool minmax_index (out uint min_index, out uint max_index, bool ignore_zero = false);

        public extern void multiply_constant (double c);

        public extern Vector reordered (uint[] indices);

        public extern void set_aranged ();

        public extern void set_constant (double c);

        public extern void set_masked (Gtk.Bitset mask, Vector v);

        public extern void sort ();

        public extern uint[] sorted_indices ();

        public double std_dev () {
            return Math.sqrt (variance ());
        }

        public extern double ssd ();

        public extern double sum ();

        public double variance () {
            return ssd () / length;
        }
    }
}
