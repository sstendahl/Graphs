# SPDX-License-Identifier: GPL-3.0-or-later
"""Python Helper - Python part."""
import io
import logging
import threading
from collections.abc import Callable

from PIL import Image

from gi.repository import GLib, Gdk, Gio, Graphs

import gio_pyio

from graphs import curve_fitting, operations, project
from graphs.canvas.canvas import Canvas
from graphs.canvas.figure import Figure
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


def _save_in_thread(
    task: Gio.Task,
    save: Callable[[], None],
    finish: Callable[[], None] = None,
) -> None:
    """Save a figure in a thread, so the window keeps responding."""

    def run() -> None:
        save()
        GLib.idle_add(done)

    def done() -> bool:
        if finish is not None:
            finish()
        task.return_boolean(True)
        return False

    threading.Thread(target=run).start()


def _save_animation(
    file: Gio.File,
    figure: Figure,
    fmt: str,
    variable: Graphs.VariableItem,
    value_in_title: bool,
) -> None:
    """Save a variable going from its minimum to its maximum and back."""
    dpi = figure.get_dpi()
    size = figure.canvas.get_width_height()
    name = variable.get_variable()
    title = figure.props.title
    step = variable.get_value_at(1) - variable.get_value_at(0)
    decimals = max(0, -int(f"{step:e}".split("e")[1]))
    duration = variable.ANIMATION_DURATION / variable.get_animation_speed()
    frame_duration = 40  # each frame takes 40 ms, corresponding to 25 fps
    n_frames = round(duration / frame_duration)

    frames = []
    for i in range(n_frames + 1):
        position = round(i / n_frames * variable.get_steps())
        variable.set_value(variable.get_value_at(position))
        if value_in_title:
            text = f"{name} = {variable.get_value():z.{decimals}f}"
            figure.props.title = f"{title} ({text})" if title else text
        rgba = io.BytesIO()
        figure.savefig(rgba, format="rgba", dpi=dpi, transparent=False)
        figure.begin_interaction()
        frame = Image.frombytes("RGBA", size, rgba.getvalue())
        frames.append(frame.convert("RGB").quantize())
    figure.detach()

    with gio_pyio.open(file, "wb") as file_like:
        frames[0].save(
            file_like,
            format=fmt,
            save_all=True,
            append_images=frames[1:] + frames[-2:0:-1],
            duration=frame_duration,
            loop=0,
            lossless=True,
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
        """Copy the figure at the size it is shown to the clipboard."""
        figure = Figure(
            data.get_selected_style_params(),
            data,
            figure_settings=data.get_figure_settings(),
        )
        figure.detach()
        dpi = figure.get_dpi()
        figure.set_size_inches(width / dpi, height / dpi)
        svg, png = io.BytesIO(), io.BytesIO()

        def save() -> None:
            figure.savefig(svg, format="svg", bbox_inches=None)
            figure.savefig(png, format="png", dpi=2 * dpi, bbox_inches=None)

        def copy() -> None:
            images = (("image/svg+xml", svg), ("image/png", png))
            Gdk.Display.get_default().get_clipboard().set_content(
                Gdk.ContentProvider.new_union([
                    Gdk.ContentProvider.new_for_bytes(
                        mime_type,
                        GLib.Bytes.new(image.getvalue()),
                    )
                    for mime_type, image in images
                ]),
            )

        _save_in_thread(task, save, copy)

    @staticmethod
    def _on_export_figure_request(
        self,
        file: Gio.File,
        settings: Gio.Settings,
        data: Graphs.Data,
        variable: Graphs.VariableItem,
        task: Gio.Task,
    ) -> None:
        items = data if variable is None else data.copy_items()
        figure = Figure(
            data.get_selected_style_params(),
            items,
            figure_settings=data.get_figure_settings(),
        )

        vector_formats = ["pdf", "eps", "ps", "svg"]
        fmt = settings.get_string("file-format")
        dpi = 100 if fmt.lower() in vector_formats else figure.get_dpi()
        width_inches = settings.get_int("width") / dpi
        height_inches = settings.get_int("height") / dpi
        figure.set_size_inches(width_inches, height_inches)

        if variable is not None:
            variable = items.get_variable_item(variable.get_variable())
            value_in_title = settings.get_boolean("value-in-title")
            _save_in_thread(task, lambda: _save_animation(
                file, figure, fmt, variable, value_in_title,
            ))
            return

        figure.detach()
        transparent = settings.get_boolean("transparent")

        def save() -> None:
            with gio_pyio.open(file, "wb") as file_like:
                figure.savefig(
                    file_like,
                    format=fmt,
                    dpi=dpi,
                    transparent=transparent,
                    bbox_inches=None,
                )

        _save_in_thread(task, save)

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
