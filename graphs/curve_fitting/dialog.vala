// SPDX-License-Identifier: GPL-3.0-or-later
namespace Graphs.CurveFitting {
    /**
     * Curve fitting dialog.
     */
    [GtkTemplate (ui = "/se/sjoerd/Graphs/ui/curve-fitting/dialog.ui")]
    private class Dialog : Adw.Dialog {
        private const string DATA_COLOR = "#1A5FB4";
        private const string FIT_COLOR = "#A51D2D";
        private const string FILL_COLOR = "#62A0EA";
        private const float FILL_ALPHA = 0.25f;

        private const string[] EQUATIONS = {
            "a*x+b", // linear
            "a*x²+b*x+c", // quadratic
            "a*exp(b*x)", // exponential
            "a*x^b", // power
            "a*log(x)+b", // log
            "L/(1+exp(-k*(x-b)))", // sigmoid
            "a*exp(-(x-mu)²/(2*s²))" // gaussian
        };

        [GtkChild]
        private unowned Adw.ComboRow equation { get; }

        [GtkChild]
        private unowned Gtk.Button confirm_button { get; }

        [GtkChild]
        private unowned Adw.EntryRow custom_equation { get; }

        [GtkChild]
        private unowned Adw.PreferencesGroup parameters_group { get; }

        [GtkChild]
        private unowned Adw.ActionRow r2_row { get; }

        [GtkChild]
        private unowned Adw.ActionRow adjusted_r2_row { get; }

        [GtkChild]
        private unowned Adw.ActionRow rmse_row { get; }

        [GtkChild]
        private unowned Adw.ActionRow sse_row { get; }

        [GtkChild]
        private unowned Gtk.Label error_label { get; }

        [GtkChild]
        private unowned Adw.ToastOverlay toast_overlay { get; }

        [GtkChild]
        private unowned Adw.OverlaySplitView split_view { get; }

        [GtkChild]
        private unowned Adw.Bin canvas_container { get; }

        [GtkChild]
        private unowned Adw.Bin residuals_container { get; }

        private Window window;
        private Settings settings;
        private Ast ast;
        private Vector x_fit;
        private HashTable<string, FittingParameter> fitting_parameters;
        private ParameterBox[] parameter_boxes = {};
        private string[] free_vars = {};
        private FigureSettings canvas_settings;
        private FigureSettings residuals_settings;
        private DataHolder data;
        private FitResult? fit_result;
        private ListStore main_canvas_items;
        private ListStore residuals_canvas_items;

        private Canvas? canvas {
            get { return canvas_container.get_child () as Canvas; }
            set { canvas_container.set_child (value); }
        }

        private Canvas? residuals_canvas {
            get { return residuals_container.get_child () as Canvas; }
            set { residuals_container.set_child (value); }
        }

        construct {
            fitting_parameters = new HashTable<string, FittingParameter> (str_hash, str_equal);
            fit_result = null;

            settings = Application.get_settings_child ("curve-fitting");
            var action_map = new SimpleActionGroup ();

            Action confidence_action = settings.create_action ("confidence");
            confidence_action.notify.connect (() => {
                if (fit_result == null) return;
                fit_curve ();
            });
            action_map.add_action (confidence_action);

            Action round_action = settings.create_action ("round-results");
            round_action.notify.connect (() => {
                if (fit_result == null) return;
                fit_curve ();
            });
            action_map.add_action (round_action);

            Action optimization_action = settings.create_action ("optimization");
            optimization_action.notify.connect (() => {
                update_bounds_visibility ();
                update_parameters ();
            });
            action_map.add_action (optimization_action);

            Action res_action = settings.create_action ("show-residuals");
            res_action.notify.connect (() => {
                bool show_residuals = settings.get_boolean ("show-residuals");
                residuals_container.set_visible (show_residuals && residuals_canvas != null);
            });
            action_map.add_action (res_action);
            bool show_residuals = settings.get_boolean ("show-residuals");
            residuals_container.set_visible (show_residuals && residuals_canvas != null);

            var toggle_sidebar_action = new SimpleAction ("toggle_sidebar", null);
            toggle_sidebar_action.activate.connect (() => {
                split_view.show_sidebar = !split_view.show_sidebar;
            });
            split_view.bind_property (
                "collapsed",
                toggle_sidebar_action,
                "enabled",
                BindingFlags.SYNC_CREATE
            );
            action_map.add_action (toggle_sidebar_action);
            insert_action_group ("win", action_map);

            custom_equation.set_text (settings.get_string ("custom-equation"));
            equation.set_selected (settings.get_enum ("equation"));
            equation.notify["selected"].connect (set_equation_from_selection);

            custom_equation.notify["text"].connect (on_custom_equation_text_changed);
        }

        private StyleParameters get_canvas_style () {
            var data = window.data;
            if (!data.figure_settings.use_custom_style) return StyleManager.get_system_style_params ();
            return StyleManager.get_system_style_params_for (data.selected_style_params);
        }

        public Dialog (Window window, DataItem item) {
            this.window = window;
            this.data = item.data;

            var style = get_canvas_style ();

            double x_min, x_max;
            item.data.get_xdata ().minmax (out x_min, out x_max);
            double padding = (x_max - x_min) * 0.025;
            x_min -= padding;
            x_max += padding;

            x_fit = new Vector.equidistant (5000, x_min, x_max, LINEAR);

            var data_curve = new DataItem (style, item.get_xdata (), item.get_ydata ());
            data_curve.name = item.name;
            data_curve.color = DATA_COLOR;
            data_curve.markersize = 13;
            data_curve.markerstyle = POINT;
            data_curve.linestyle = NONE;
            data_curve.plottype = LINE;

            var fitted_curve = new DataItem (style, new Vector.empty (), new Vector.empty ());
            fitted_curve.color = FIT_COLOR;
            fitted_curve.plottype = LINE;

            var fill = new FillItem (style, new Vector.empty (), new Vector.empty (), new Vector.empty ());
            fill.color = FILL_COLOR;
            fill.alpha = FILL_ALPHA;

            var residuals = new DataItem (style, new Vector.empty (), new Vector.empty ());
            residuals.color = DATA_COLOR;
            residuals.markersize = 13;
            residuals.markerstyle = POINT;
            residuals.linestyle = NONE;
            residuals.plottype = LINE;

            var marker = new MarkerItem (style, HORIZONTAL, 0);
            marker.linewidth = 0.5;
            marker.linestyle = DASHED;

            main_canvas_items = new ListStore (typeof (Item));
            main_canvas_items.append (fitted_curve);
            main_canvas_items.append (fill);
            main_canvas_items.append (data_curve);

            residuals_canvas_items = new ListStore (typeof (Item));
            residuals_canvas_items.append (residuals);
            residuals_canvas_items.append (marker);

            var figure_settings = window.data.figure_settings;

            canvas_settings = new FigureSettings.default ();
            canvas_settings.bottom_label = figure_settings.bottom_label;
            canvas_settings.left_label = figure_settings.left_label;
            canvas_settings.bottom_unit = item.xunit;
            canvas_settings.left_unit = item.yunit;
            canvas_settings.min_bottom = x_min;
            canvas_settings.max_bottom = x_max;

            residuals_settings = new FigureSettings.default ();
            residuals_settings.bottom_label = figure_settings.bottom_label;
            residuals_settings.bottom_unit = item.xunit;
            residuals_settings.left_label = _("Residuals");
            residuals_settings.min_left = -1;
            residuals_settings.max_left = 1;
            residuals_settings.min_bottom = x_min;
            residuals_settings.max_bottom = x_max;
            residuals_settings.legend = false;

            load_canvas ();
            Adw.StyleManager.get_default ().notify.connect (load_canvas);
            set_equation_from_selection ();

            present (window);
        }

        private void load_canvas () {
            var style = get_canvas_style ();
            canvas = PythonHelper.create_canvas (style, main_canvas_items, false, canvas_settings);
            residuals_canvas = PythonHelper.create_canvas (style, residuals_canvas_items, false, residuals_settings);
            residuals_container.set_visible (settings.get_boolean ("show-residuals"));
        }

        private void fit_curve () {
            var problem = new FitProblem ();
            problem.data = data;
            problem.free_vars = free_vars;
            problem.expression = ast;
            try {
                problem.program = ast_to_program (ast, "x", true);
            } catch (MathError e) {
                set_results (EQUATION);
                return;
            }
            problem.optimization = settings.get_string ("optimization");

            FittingParameter[] parameters = new FittingParameter[free_vars.length];
            for (int i = 0; i < free_vars.length; i++) {
                parameters[i] = fitting_parameters.get (free_vars[i]);
            }
            problem.parameters = parameters;

            fit_result = new FitResult ();
            set_results (PythonHelper.curve_fit (problem, fit_result));
        }

        private void set_results (CurveFittingError error) {
            var fitted_curve = (DataItem) main_canvas_items.get_item (0);
            var fill = (FillItem) main_canvas_items.get_item (1);
            var data_curve = (DataItem) main_canvas_items.get_item (2);
            var residuals = (DataItem) residuals_canvas_items.get_item (0);

            error_label.visible = error != CurveFittingError.NONE;
            parameters_group.visible = parameter_boxes.length > 0;

            if (error != CurveFittingError.NONE) {
                error_label.label = error.to_text ();
                foreach (unowned ParameterBox box in parameter_boxes) {
                    box.subtitle = "—";
                    box.copy_button.sensitive = false;
                }
                r2_row.subtitle = "—";
                adjusted_r2_row.subtitle = "—";
                rmse_row.subtitle = "—";
                sse_row.subtitle = "—";
                confirm_button.set_sensitive (false);
                fit_result = null;

                fitted_curve.visible = false;
                fill.visible = false;
                residuals.visible = false;
                residuals_settings.min_left = -1;
                residuals_settings.max_left = 1;

                return;
            }

            fitted_curve.visible = true;
            residuals.visible = true;

            confirm_button.set_sensitive (true);
            if (fit_result == null) return;

            unowned var fitted_equation_str = fit_result.fitted_equation;
            Ast fitted_equation;
            Program program;
            try {
                fitted_equation = expression_to_ast (fitted_equation_str);
                program = ast_to_program (fitted_equation);
            } catch (MathError e) { assert_not_reached (); }
            var y_fit = program.eval (x_fit);
            double r2, adjusted_r2, rmse, sse;

            unowned double[] covars = fit_result.covars;
            unowned double[] parameters = fit_result.parameters;
            int conf_level = settings.get_enum ("confidence");

            unowned var xdata = data.get_xdata ();

            uint n = xdata.length;
            uint n_params = free_vars.length;
            var residuals_data = new Vector.empty (n);
            fit_metrics (
                data.get_ydata ().data,
                program.eval (xdata).data,
                residuals_data.data,
                n,
                n_params,
                out r2,
                out adjusted_r2,
                out rmse,
                out sse
            );
            residuals.data = new DataHolder (xdata, residuals_data, null, null);
            fitted_curve.data = new DataHolder (x_fit, y_fit, null, null);
            fitted_curve.name = "Y = " + ast_to_expression (ast);

            if (conf_level > 0) {
                try {
                    Program[] derivatives = new Program[n_params];
                    for (uint i = 0; i < n_params; i++) {
                        unowned string derivative_str = fit_result.derivatives[i];
                        var derivative = ast_to_program (expression_to_ast (derivative_str), "x", true);
                        derivative.set_parameters (free_vars, parameters);
                        derivatives[i] = (owned) derivative;
                    }
                    fill.data = calculate_confidence (x_fit, y_fit, covars, derivatives, conf_level);
                    fill.visible = true;
                } catch (MathError e) {
                    fill.visible = false;
                }
            } else {
                fill.visible = false;
            }

            double min_y, max_y;
            double tmp_min_y, tmp_max_y;

            fill.data.get_lower ().minmax (out min_y, out max_y);
            fill.data.get_upper ().minmax (out tmp_min_y, out tmp_max_y);
            min_y = double.min (min_y, tmp_min_y);
            max_y = double.max (max_y, tmp_max_y);
            data_curve.get_ydata ().minmax (out tmp_min_y, out tmp_max_y);
            min_y = double.min (min_y, tmp_min_y);
            max_y = double.max (max_y, tmp_max_y);
            double padding = (max_y - min_y) * 0.025;
            canvas_settings.min_left = min_y - padding;
            canvas_settings.max_left = max_y + padding;

            residuals.get_ydata ().minmax (out min_y, out max_y);
            double max_residual = double.max (Math.fabs (min_y), Math.fabs (max_y));
            if (max_residual > 0)
                max_residual *= 1.1;
            else
                max_residual = 1;
            residuals_settings.min_left = -max_residual;
            residuals_settings.max_left = max_residual;

            for (int i = 0; i < n_params; i++) {
                double err = Math.sqrt (covars[i * n_params + i]) * conf_level;
                parameter_boxes[i].subtitle = format_number (parameters[i]);
                if (err > 0) parameter_boxes[i].subtitle += " ± " + format_number (err);
                parameter_boxes[i].copy_button.sensitive = true;
            }
            r2_row.subtitle = format_number (r2);
            adjusted_r2_row.subtitle = format_number (adjusted_r2);
            rmse_row.subtitle = format_number (rmse);
            sse_row.subtitle = format_number (sse);
        }

        private string format_number (double number) {
            if (!settings.get_boolean ("round-results")) return "%.15g".printf (number);

            string text = "%#.3g".printf (number);
            return text.has_suffix (".") ? text[0:-1] : text;
        }

        private void update_parameters () {
            if (parameter_boxes.length == 0) return;

            var error = CurveFittingError.NONE;
            foreach (unowned ParameterBox row in parameter_boxes) {
                var row_error = update_parameter (row);
                if (error == CurveFittingError.NONE) error = row_error;
            }

            if (error == CurveFittingError.NONE) {
                fit_curve ();
            } else {
                set_results (error);
            }
        }

        private CurveFittingError update_parameter (ParameterBox row) {
            double init, low = -double.INFINITY, high = double.INFINITY;
            bool value_error = false;

            var widget = row.initial;
            if (try_evaluate_string (widget.get_text (), out init)) {
                widget.remove_css_class ("error");
            } else {
                widget.add_css_class ("error");
                value_error = true;
            }

            widget = row.lower_bound;
            if (!widget.visible || try_evaluate_string (widget.get_text (), out low)) {
                widget.remove_css_class ("error");
            } else {
                widget.add_css_class ("error");
                value_error = true;
            }

            widget = row.upper_bound;
            if (!widget.visible || try_evaluate_string (widget.get_text (), out high)) {
                widget.remove_css_class ("error");
            } else {
                widget.add_css_class ("error");
                value_error = true;
            }

            if (value_error) return CurveFittingError.VALUE;

            if (low >= high) {
                row.lower_bound.add_css_class ("error");
                row.upper_bound.add_css_class ("error");
                return CurveFittingError.BOUNDS;
            }

            if (!(low <= init <= high)) {
                row.initial.add_css_class ("error");
                return CurveFittingError.BOUNDS;
            }

            var param = row.param;
            param.set_initial (init);
            param.set_lower_bound (low);
            param.set_upper_bound (high);
            return CurveFittingError.NONE;
        }

        private void update_bounds_visibility () {
            bool visible = settings.get_enum ("optimization") > 0;
            foreach (unowned ParameterBox box in parameter_boxes) {
                box.set_bounds_visible (visible);
            }
        }

        private void on_custom_equation_text_changed () {
            // Only validate if custom equation is visible
            if (equation.get_selected () != 7) return;

            if (handle_new_equation (custom_equation.get_text ())) {
                custom_equation.remove_css_class ("error");
            } else {
                custom_equation.add_css_class ("error");
            }
        }

        private void set_equation_from_selection () {
            int selected = (int) equation.get_selected ();

            unowned string new_equation;
            if (selected != 7) {
                // Preset equation
                new_equation = EQUATIONS[selected];
                this.equation.set_subtitle (@"Y=$new_equation");
                custom_equation.set_visible (false);
            } else {
                // Custom equation
                new_equation = custom_equation.get_text ();
                this.equation.set_subtitle ("");
                custom_equation.set_visible (true);
            }

            handle_new_equation (new_equation);
        }

        private bool handle_new_equation (string equation) {
            foreach (unowned ParameterBox box in parameter_boxes) {
                parameters_group.remove (box);
            }
            parameter_boxes = {};

            try {
                ast = expression_to_ast (equation);
                free_vars = get_free_variables (ast);

                if (free_vars.length == 0) {
                    set_results (CurveFittingError.EQUATION);
                    return false;
                }

                var new_map = new HashTable<string, FittingParameter> (str_hash, str_equal);
                FittingParameter param;
                bool use_bounds = settings.get_enum ("optimization") > 0;
                foreach (unowned string variable in free_vars) {
                    if (fitting_parameters.contains (variable)) {
                        param = fitting_parameters.get (variable);
                    } else {
                        param = new FittingParameter (variable);
                    }

                    var p_box = new ParameterBox (param);
                    p_box.set_bounds_visible (use_bounds);

                    p_box.copied.connect (on_copied);
                    p_box.initial.notify["text"].connect (update_parameters);
                    p_box.upper_bound.notify["text"].connect (update_parameters);
                    p_box.lower_bound.notify["text"].connect (update_parameters);

                    parameters_group.add (p_box);
                    parameter_boxes += p_box;
                    new_map.set (variable, param);
                }
                fitting_parameters = new_map;

                update_parameters ();
                return true;
            } catch (MathError e) {
                set_results (CurveFittingError.EQUATION);
                return false;
            }
        }

        private void on_copied () {
            toast_overlay.add_toast (new Adw.Toast (_("Copied to Clipboard")));
        }

        [GtkCallback]
        private void on_accept () {
            settings.set_enum ("equation", (int) equation.get_selected ());
            settings.set_string ("custom-equation", custom_equation.get_text ());
            string suffix = "";
            int n = 2;
            while (is_suffix_taken (suffix)) {
                suffix = @"_$n";
                n++;
            }
            add_suffix (ast.root (), suffix);

            var style = window.data.selected_style_params;
            var fit = new EquationItem (style, ast) {
                name = "Y = " + ast_to_expression (ast),
            };
            Item[] items = {fit};
            for (int i = 0; i < free_vars.length; i++) {
                double value = fit_result.parameters[i];
                double error = Math.sqrt (fit_result.covars[i * free_vars.length + i]);
                var variable = new VariableItem (free_vars[i] + suffix, value);
                if (error > 0) {
                    variable.min = value - error;
                    variable.max = value + error;
                }
                items += variable;
            }

            int conf_level = settings.get_enum ("confidence");
            Binding? binding = null;
            if (conf_level > 0) {
                string fitted = fit_result.fitted_equation;
                string spread = "%d*sqrt(%s)".printf (conf_level, fit_result.variance);
                var band = new FillItem (style, new Vector.empty (), new Vector.empty (), new Vector.empty ()) {
                    name = "%s ± %dσ".printf (fit.name, conf_level),
                };
                try {
                    band.set_upper_equation (expression_to_ast (@"($fitted) + $spread"));
                    band.set_lower_equation (expression_to_ast (@"($fitted) - $spread"));
                    binding = fit.bind_property ("color", band, "color");
                    items += band;
                } catch {}
            }
            window.data.add_items (items);
            if (binding != null) binding.unbind ();

            window.data.optimize_limits ();
            close ();
        }

        private void add_suffix (Expression? expression, string suffix) {
            if (expression == null) return;
            if (expression.type () == VARIABLE && expression.name () != "x") {
                expression.set_name (expression.name () + suffix);
            }
            add_suffix (expression.left (), suffix);
            add_suffix (expression.right (), suffix);
        }

        private bool is_suffix_taken (string suffix) {
            foreach (unowned string name in free_vars) {
                if (window.data.get_variable_item (name + suffix) != null) return true;
            }
            return false;
        }
    }

    [GtkTemplate (ui = "/se/sjoerd/Graphs/ui/curve-fitting/parameters.ui")]
    private class ParameterBox : Adw.ExpanderRow {

        [GtkChild]
        public unowned Gtk.Button copy_button { get; }

        [GtkChild]
        public unowned Adw.EntryRow initial { get; }

        [GtkChild]
        public unowned Adw.EntryRow upper_bound { get; }

        [GtkChild]
        public unowned Adw.EntryRow lower_bound { get; }

        public FittingParameter param { get; construct set; }

        public signal void copied ();

        public ParameterBox (FittingParameter param) {
            this.param = param;
            this.title = param.get_name ();
            initial.set_text (param.get_initial ().to_string ());
            lower_bound.set_text (param.get_lower_bound ().to_string ());
            upper_bound.set_text (param.get_upper_bound ().to_string ());
        }

        public void set_bounds_visible (bool visible) {
            upper_bound.set_visible (visible);
            lower_bound.set_visible (visible);
        }

        [GtkCallback]
        private void on_copy () {
            get_clipboard ().set_text (subtitle);
            copied ();
        }
    }
}
