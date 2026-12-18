// SPDX-License-Identifier: GPL-3.0-or-later
namespace Graphs.MathTools {
    private const double REL_TOL = 1e-9;
    private const double ABS_TOL = 1e-4;

    private const double PI_THRESH = 0.00010000314159265359; // 1e-4 + 1e-9 * pi
    private const double E_THRESH = 0.00010000271828182846; // 1e-4 + 1e-9 * e

    /**
     * Whether or not two values are close to each other.
     */
    public bool is_close (double a, double b) {
        return Math.fabs (a - b) <= Math.fmax (REL_TOL * Math.fmax (a.abs (), b.abs ()), ABS_TOL);
    }

    /**
     * Wether or not two values contain values close to each other.
     */
    public bool all_close (double[] a, double[] b)
        requires (a.length == b.length) {
        for (uint i = 0; i < a.length; i++) {
            if (!is_close (a[i], b[i])) return false;
        }
        return true;
    }

    /**
     * String representation of a double, prettifies for typical constants
     * such as integer values of pi and e.
     */
    public string prettyprint_double (double val) {
        if (val == 0) {
            return "0";
        }
        StringBuilder builder = new StringBuilder ();

        if (val < 0) {
            val *= -1;
            builder.append_c ('-');
        }

        // check if it is a multiple of pi
        double remainder = Math.fmod (val, Math.PI);
        if (remainder <= PI_THRESH || remainder >= Math.PI - PI_THRESH) {
            // fast rounding check evasion
            double factor = Math.floor (val / Math.PI + 0.5);
            if (factor != 0) {
                if (factor != 1) builder.append ("%.15g".printf (factor));
                builder.append ("pi");
                return builder.free_and_steal ();
            }
        }

        // or e
        remainder = Math.fmod (val, Math.E);
        if (remainder <= E_THRESH || remainder >= Math.E - E_THRESH) {
            // fast rounding check evasion
            double factor = Math.floor (val / Math.E + 0.5);
            if (factor != 0) {
                if (factor != 1) builder.append ("%.15g".printf (factor));
                builder.append_c ('e');
                return builder.free_and_steal ();
            }
        }

        builder.append ("%.15g".printf (val));
        return builder.free_and_steal ();
    }

    /**
     * Round a number to specified digits.
     */
    public static double sig_fig_round (double number, int digits) {
        if (number == 0) return 0.0;

        double abs_number = Math.fabs (number);
        int power = (int) Math.floor (Math.log10 (abs_number));

        int scale_power = digits - power - 1;
        double factor = Math.pow (10.0, scale_power);

        return Math.round (number * factor) / factor;
    }

    public static Vector evaluate_expression (Ast expr, uint length, string variable) throws MathError {
        Vector input = new Vector.arange (length);
        return ast_to_program (expr, variable).eval (input);
    }

    public static DataHolder program_to_data (Program program, double xstart, double xstop, int steps = 5000, Scale scale = Scale.LINEAR) throws MathError {
        Vector xdata = new Vector.equidistant (steps, xstart, xstop, scale);
        Vector ydata = program.eval (xdata);

        int filtered_size = filter_nonfinite (xdata.data, ydata.data, xdata.length);
        if (filtered_size < xdata.length) {
            xdata.data.resize (filtered_size);
            ydata.data.resize (filtered_size);
        }
        return new DataHolder ((owned) xdata, (owned) ydata, null, null);
    }

    public static DataHolder equation_to_data (Ast equation, double xstart, double xstop, int steps = 5000, Scale scale = Scale.LINEAR) throws MathError {
        return program_to_data (ast_to_program (equation), xstart, xstop, steps, scale);
    }


    public static Vector interpolate (Vector x_data, Vector y_data, Vector targets) {
        var result = new Vector.empty (targets.length);
        uint point_count = uint.min (x_data.length, y_data.length);

        if (point_count == 0) {
            return result;
        }

        int[] indices = new int[point_count];

        for (int i = 0; i < point_count; i++) {
            indices[i] = i;
        }

        qsort_with_data<int> (indices, sizeof (int), (index_a, index_b) => {
                    if (x_data.data[index_a] < x_data.data[index_b]) return -1;
                    if (x_data.data[index_a] > x_data.data[index_b]) return 1;
                    return 0;
                });

        for (int i = 0; i < targets.length; i++) {
            double target = targets.data[i];

            int first = indices[0];
            int last = indices[point_count - 1];

            if (target <= x_data.data[first]) {
                result.data[i] = y_data.data[first];
                continue;
            }

            if (target >= x_data.data[last]) {
                result.data[i] = y_data.data[last];
                continue;
            }

            uint low = 0;
            uint high = point_count - 1;

            while (high - low > 1) {
                uint mid = (low + high) / 2;

                if (x_data.data[indices[mid]] <= target) {
                    low = mid;
                } else {
                    high = mid;
                }
            }

            int lower = indices[low];
            int upper = indices[high];

            double x_lower = x_data.data[lower];
            double x_upper = x_data.data[upper];
            double y_lower = y_data.data[lower];
            double y_upper = y_data.data[upper];

            double dx = x_upper - x_lower;

            result.data[i] = dx == 0
                ? y_lower
                : y_lower + (target - x_lower) / dx * (y_upper - y_lower);
        }

        return result;
    }

    public static bool validate_expression (Ast expression, bool allow_parameters = false) {
        try {
            ast_to_program (expression, "x", allow_parameters);
            return true;
        } catch (MathError e) {
            return false;
        }
    }

    public static bool validate_equation (string equation, bool allow_parameters = false) {
        try {
            return validate_expression (expression_to_ast (equation), allow_parameters);
        } catch (MathError e) {
            return false;
        }
    }

    public static void sort_data (
        Vector xdata, Vector ydata, Vector? xerr, Vector? yerr,
        out Vector out_xdata, out Vector out_ydata, out Vector? out_xerr, out Vector? out_yerr
    ) {
        uint[] indices = xdata.sorted_indices ();
        out_xdata = xdata.reordered (indices);
        out_ydata = ydata.reordered (indices);
        out_xerr = xerr == null ? null : xerr.reordered (indices);
        out_yerr = yerr == null ? null : yerr.reordered (indices);
    }

    [CCode (cname = "filter_nonfinite")]
    private extern int filter_nonfinite (
        [CCode (array_length = false)]
        double[] xdata,
        [CCode (array_length = false)]
        double[] ydata,
        size_t n
    );
}
