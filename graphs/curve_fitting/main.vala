// SPDX-License-Identifier: GPL-3.0-or-later
namespace Graphs {
    public class FittingParameter {
        private string name;
        private double initial = 1d;
        private double lower_bound = -double.INFINITY;
        private double upper_bound = double.INFINITY;

        public FittingParameter (owned string name) {
            this.name = (owned) name;
        }

        public unowned string get_name () {
            return name;
        }

        public double get_initial () {
            return initial;
        }

        public void set_initial (double initial) {
            this.initial = initial;
        }

        public double get_lower_bound () {
            return lower_bound;
        }

        public void set_lower_bound (double lower_bound) {
            this.lower_bound = lower_bound;
        }

        public double get_upper_bound () {
            return upper_bound;
        }

        public void set_upper_bound (double upper_bound) {
            this.upper_bound = upper_bound;
        }
    }

    public class FitProblem {
        public DataHolder data;
        public string[] free_vars;
        public Ast expression;
        public Program program;
        public string optimization;
        public FittingParameter[] parameters;
    }

    public class FitResult {
        public double[] parameters;
        public double[] covars;
        public string fitted_equation;
        public string variance;
        public string[] derivatives;

        // Python cannot mutate specific field types
        public void set_parameters (owned double[] parameters) {
            this.parameters = (owned) parameters;
        }

        public void set_covars (owned double[] covars) {
            this.covars = (owned) covars;
        }

        public void set_derivatives (owned string[] derivatives) {
            this.derivatives = (owned) derivatives;
        }
    }

    public enum CurveFittingError {
        NONE,
        VALUE,
        BOUNDS,
        SINGULAR,
        CONVERGENCE,
        DOMAIN,
        EQUATION,
        CONFIDENCE;

        public unowned string to_text () {
            switch (this) {
                case VALUE: return _("Please enter valid \nnumeric parameters.");
                case BOUNDS: return _("Constraint error: ensure \nLower < Initial < Upper.");
                case SINGULAR: return _("Matrix error: Data is \ninsufficient for this model.");
                case CONVERGENCE: return _("Fit failed: Max iterations \nreached without converging.");
                case DOMAIN: return _("Domain error: Equation not \nvalid for this data range.");
                case EQUATION: return _("Invalid equation: Check \nsyntax and variables.");
                case CONFIDENCE: return _("Confidence band error: \nCovariance matrix is unstable.");
                default: assert_not_reached ();
            }
        }
    }
}
