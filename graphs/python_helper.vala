// SPDX-License-Identifier: GPL-3.0-or-later
// Python Helper - Vala Part
namespace Graphs {
    public class PythonHelper : Object {
        private static PythonHelper instance;

        construct {
            instance = this;
        }

        protected signal Canvas create_canvas_request (StyleParameters parameters, ListModel items, bool interactive, FigureSettings? figure_settings);
        public static Canvas create_canvas (StyleParameters parameters, ListModel items, bool interactive = false, FigureSettings? figure_settings = null) {
            return instance.create_canvas_request.emit (parameters, items, interactive, figure_settings);
        }

        protected signal Window create_window_request ();
        public static Window create_window () {
            return instance.create_window_request ();
        }

        protected signal CurveFittingError curve_fit_request (FitProblem problem, FitResult result);
        public static CurveFittingError curve_fit (FitProblem problem, FitResult result) {
            return instance.curve_fit_request.emit (problem, result);
        }

        public signal void copy_figure_request (Data data, int width, int height, Task task);
        public static async void copy_figure (Data data, int width, int height) {
            SourceFunc callback = copy_figure.callback;
            var task = new Task (null, null, () => callback ());
            instance.copy_figure_request.emit (data, width, height, task);
            yield;
        }

        public signal void export_figure_request (
            File file, Settings settings, Data data, VariableItem? variable, Task task
        );
        public static async void export_figure (File file, Settings settings, Data data, VariableItem? variable) {
            SourceFunc callback = export_figure.callback;
            var task = new Task (null, null, () => callback ());
            instance.export_figure_request.emit (file, settings, data, variable, task);
            yield;
        }

        public signal bool has_singularities_request (EquationItem item, double xstart, double xstop);
        public static bool has_singularities (EquationItem item, double xstart, double xstop) {
            return instance.has_singularities_request.emit (item, xstart, xstop);
        }

        public signal void load_project_request (File file, ProjectParseFlags flags);
        public string load_project_error { private get; public set; }
        private Project? _loaded_project = null;

        public void set_loaded_project (Project project) {
            _loaded_project = project;
        }

        public static Project load_project (File file, ProjectParseFlags flags = NONE) throws ProjectParseError {
            instance._loaded_project = null;
            instance.load_project_request.emit (file, flags);
            Project? project = (owned) instance._loaded_project;
            if (project == null) {
                var error = instance.load_project_error;
                switch (error) {
                    case "LEGACY_MIGRATION_DISALLOWED":
                        throw new ProjectParseError.LEGACY_MIGRATION_DISALLOWED (_("Importing Legacy Projects is disallowed."));
                    case "BETA_DISALLOWED":
                        throw new ProjectParseError.BETA_DISALLOWED (_("Importing Beta Projects is disallowed."));
                    default:
                        throw new ProjectParseError.INVALID_PROJECT (error);
                }
            }
            return project;
        }

        protected signal void perform_operation_request (Window window, string name);
        public static void perform_operation (Window window, string name) {
            instance.perform_operation_request.emit (window, name);
        }

        protected signal void python_method_request (Object object, string method);
        public static void run_method (Object object, string method) {
            instance.python_method_request.emit (object, method);
        }

        public signal void save_project_request (File file, Project project);
        public static void save_project (File file, Project project) {
            instance.save_project_request.emit (file, project);
        }

        protected signal string simplify_expression_request (Ast input);
        public static Ast simplify_expression (Ast input) throws MathError {
            string? simplified = instance.simplify_expression_request.emit (input);
            if (simplified == null) throw new MathError.DOMAIN ("unsupported expression");
            return expression_to_ast (simplified);
        }
    }

    public unowned string get_version () {
        return Config.VERSION;
    }

    public unowned string python_data_linestyle_to_style (DataLinestyle linestyle) {
        return linestyle.to_style ();
    }

    public unowned string python_data_markerstyle_to_style (DataMarkerstyle markerstyle) {
        return markerstyle.to_style ();
    }

    public unowned string python_data_plot_type_to_style (DataPlotType plottype) {
        return plottype.to_style ();
    }

    public unowned string python_data_step_position_to_style (DataStepPosition stepposition) {
        return stepposition.to_style ();
    }

    public unowned string python_data_bar_align_to_style (DataBarAlign baralign) {
        return baralign.to_style ();
    }

    public unowned string python_equation_linestyle_to_style (EquationLinestyle linestyle) {
        return linestyle.to_style ();
    }

    public unowned string python_grid_axis_to_style (GridAxis grid_axis) {
        return grid_axis.to_style ();
    }
}
