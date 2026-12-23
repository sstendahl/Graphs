# SPDX-License-Identifier: GPL-3.0-or-later
"""Python Helper - Python part."""
import logging

from gi.repository import Gio, Graphs

from graphs import curve_fitting, export_figure, operations, project
from graphs.canvas.canvas import Canvas
from graphs.math import ast
from graphs.window import PythonWindow

from matplotlib import rcParams, rcParamsDefault

import sympy
from sympy.abc import x
from sympy.calculus.singularities import singularities

_REQUESTS = (
    "copy-figure",
    "create-canvas",
    "create-window",
    "curve-fit",
    "export-figure",
    "has-singularities",
    "load-project",
    "perform-operation",
    "python-method",
    "save-project",
    "simplify-expression",
)

FIGURE_IGNORELIST = (
    "custom_style",
    "use_custom_style",
    "min_selected",
    "max_selected",
    "hide_unselected",
    "lock_min_bottom",
    "lock_max_bottom",
    "lock_min_top",
    "lock_max_top",
    "lock_min_left",
    "lock_max_left",
    "lock_min_right",
    "lock_max_right",
)


class PythonHelper(Graphs.PythonHelper):
    """Python helper for python only calls."""

    def __init__(self):
        super().__init__()
        for request in _REQUESTS:
            request = request + "-request"
            self.connect(
                request,
                getattr(self, "_on_" + request.replace("-", "_")),
            )

    @staticmethod
    def _on_create_canvas_request(
        self,
        params: Graphs.StyleParameters,
        items: Gio.ListModel,
        interactive: bool,
        figure_settings: Graphs.FigureSettings,
    ) -> Graphs.Canvas:
        rcParams.update(rcParamsDefault)
        canvas = Canvas(
            params,
            items,
            interactive=interactive,
            figure_settings=figure_settings,
        )

        if figure_settings is not None:
            for prop in dir(figure_settings.props):
                if prop in FIGURE_IGNORELIST:
                    continue
                figure_settings.bind_property(prop, canvas.figure, prop, 1)

        return canvas

    @staticmethod
    def _on_create_window_request(self) -> Graphs.Window:
        return PythonWindow()

    @staticmethod
    def _on_curve_fit_request(
        self,
        problem: Graphs.FitProblem,
        result: Graphs.FitResult,
    ) -> Graphs.CurveFittingError:
        return curve_fitting.fit_curve(problem, result)

    @staticmethod
    def _on_copy_figure_request(
        self,
        data: Graphs.Data,
        width: int,
        height: int,
        task: Gio.Task,
    ) -> None:
        export_figure.copy_figure(data, width, height, task)

    @staticmethod
    def _on_export_figure_request(
        self,
        file: Gio.File,
        settings: Gio.Settings,
        data: Graphs.Data,
        variable: Graphs.VariableItem,
        task: Gio.Task,
    ) -> None:
        export_figure.export_figure(file, settings, data, variable, task)

    @staticmethod
    def _on_has_singularities_request(
        self,
        item: Graphs.EquationItem,
        xstart: float,
        xstop: float,
    ) -> None:
        domain = sympy.Interval(xstart, xstop)
        return singularities(ast.sympify_item(item), x, domain)

    @staticmethod
    def _on_load_project_request(
        self,
        file: Gio.File,
        flags: Graphs.ProjectParseFlags,
    ) -> None:
        try:
            self.set_loaded_project(project.read_project_file(file, flags))
        except project.ProjectParseError as error:
            if error.log:
                logging.exception(error)
            self.props.load_project_error = error.message

    @staticmethod
    def _on_perform_operation_request(
        self,
        window: Graphs.Window,
        name: str,
    ) -> None:
        operations.perform_operation(window, name)

    @staticmethod
    def _on_python_method_request(self, obj, method: str) -> None:
        getattr(obj, method)()

    @staticmethod
    def _on_save_project_request(
        self,
        file: Gio.File,
        p: Graphs.Project,
    ) -> None:
        project.save_project(file, p)

    @staticmethod
    def _on_simplify_expression_request(self, expression: str) -> str:
        simplified = sympy.simplify(ast.sympify(expression))
        if not ast.is_supported(simplified):
            return None
        return str(simplified)
