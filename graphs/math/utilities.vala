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

    public static Vector evaluate_expression (Ast expr, uint length, string variable) throws MathError {
        Vector input = new Vector.arange (length);
        return ast_to_program (expr, variable).eval (input);
    }

    public static VectorPair program_to_data (Program program, double xstart, double xstop, int steps = 5000, Scale scale = Scale.LINEAR) throws MathError {
        Vector xdata = new Vector.equidistant (steps, xstart, xstop, scale);
        Vector ydata = program.eval (xdata);
        return new VectorPair (xdata, ydata).filter_nonfinite ();
    }

    public static VectorPair equation_to_data (Ast equation, double xstart, double xstop, int steps = 5000, Scale scale = Scale.LINEAR) throws MathError {
        return program_to_data (ast_to_program (equation), xstart, xstop, steps, scale);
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
        VectorPair xydata, Vector? xerr, Vector? yerr,
        out VectorPair out_xydata, out Vector? out_xerr, out Vector? out_yerr
    ) {
        uint[] indices;
        out_xydata = xydata.sorted (out indices);
        out_xerr = xerr == null ? null : xerr.reordered (indices);
        out_yerr = yerr == null ? null : yerr.reordered (indices);
    }
}

