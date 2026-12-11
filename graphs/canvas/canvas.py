# SPDX-License-Identifier: GPL-3.0-or-later
"""
Custom canvas implementation.

Acts as an interface between matplotlib and GObject and contains a custom
implementation of a `SpanSelector` as well as a dummy toolbar used for
interactive navigation in conjunction with graphs-specific structures.
"""
import math
import time

import cairo

from gi.repository import Adw, GObject, Gdk, Gio, Graphs, Gtk

from graphs.canvas.figure import AXES_DIRECTIONS, Figure

from matplotlib import backend_tools as tools
from matplotlib.backend_bases import (
    FigureCanvasBase,
    MouseEvent,
    NavigationToolbar2,
)
from matplotlib.backends.backend_gtk4cairo import FigureCanvas
from matplotlib.widgets import SpanSelector

_SCROLL_SCALE = 1.08
_INFINITY_MARGIN = 1e-3
_SLOW_FRAME = 0.02


def _stop_at_infinity(current, new, keep_length: bool) -> tuple:
    """Prevent limits on an inverse scale from passing infinity."""
    if None in new:
        return tuple(current)
    old = [1 / value for value in current]
    reciprocals = [1 / value for value in new]
    lowest = min(reciprocals)
    floor = min(min(old), _INFINITY_MARGIN * abs(old[0] - old[1]))
    if lowest < floor and keep_length:
        reciprocals = [value - lowest + floor for value in reciprocals]
    elif lowest < floor:
        reciprocals = [max(value, floor) for value in reciprocals]
    limits = tuple(1 / value for value in reciprocals)
    if not all(map(math.isfinite, limits)):
        return tuple(current)
    return limits


class Canvas(Graphs.Canvas, FigureCanvas):
    """Custom Canvas."""

    __gtype_name__ = "GraphsPythonCanvas"

    def __init__(
        self,
        style_params: Graphs.StyleParameters,
        items: Gio.ListModel,
        interactive: bool = True,
        figure_settings: Graphs.FigureSettings = None,
    ):
        """
        Create the canvas.

        Create figure, axes and define rubberband_colors based on the current
        style context. Bind `items` to `data.items` and all figure settings
        attributes to their respective values.
        """
        Graphs.Canvas.__init__(
            self,
            hexpand=True,
            vexpand=True,
        )
        figure = Figure(style_params, items, self, figure_settings)
        self.props.figure = figure
        self._figure_settings = figure_settings
        self._idle_draw_id = 0
        self.set_draw_func(self._draw_func)
        FigureCanvasBase.__init__(self, figure=figure)
        self._rubberband_rect = None
        self._low_resolution = False
        self._slow_frames = False

        self.connect("notify::scale-factor", self._update_device_pixel_ratio)
        self.connect("resize", self._on_resize)

        # Handle stuff only used if the canvas is interactive
        if interactive:
            self._setup_interactive()

    def _setup_interactive(self):
        self._xfrac, self._yfrac = None, None
        self.mpl_connect("pick_event", self._on_pick)
        self.mpl_connect("motion_notify_event", self._set_mouse_fraction)
        self._make_ticklabels_pickable()

        # Reference is created by the toolbar itself
        _DummyToolbar(self)

        click = Gtk.GestureClick()
        click.set_button(0)  # All buttons.
        click.connect("pressed", self.button_press_event)
        click.connect("update", self.handle_touch_update)
        click.connect("released", self.button_release_event)
        click.connect("cancel", lambda *_args: self.end_interaction())
        self.add_controller(click)

        motion = Gtk.EventControllerMotion()
        motion.connect("motion", self.motion_notify_event)
        motion.connect("enter", self.enter_notify_event)
        motion.connect("leave", self.leave_notify_event)
        self.add_controller(motion)

        scroll = Gtk.EventControllerScroll.new(
            Gtk.EventControllerScrollFlags.BOTH_AXES,
        )
        self._scroll_timeout_id = None
        scroll.connect("scroll", self.scroll_event)
        scroll.connect("scroll-end", self._on_scroll_end)
        self.add_controller(scroll)

        zoom = Gtk.GestureZoom.new()
        zoom.connect("scale-changed", self.zoom_event)
        zoom.connect("end", self.end_zoom_event)
        self.add_controller(zoom)

        def rgba_to_tuple(rgba):
            return (rgba.red, rgba.green, rgba.blue, rgba.alpha)

        style_manager = Adw.StyleManager()
        rgba = style_manager.get_accent_color_rgba()
        self.rubberband_edge_color = rgba_to_tuple(rgba)
        rgba.alpha = 0.2
        self.rubberband_fill_color = rgba_to_tuple(rgba)
        self.highlight = _Highlight(self)
        self.connect("notify::mode", self._on_mode_change)
        self._on_mode_change()

        for item in ("min", "max"):
            self.connect(
                f"notify::{item}-selected",
                lambda _a,
                _b: self.highlight.load(self),
            )

    def locked_limits(self, axis, dim: str) -> tuple[bool, bool]:
        """Whether the lower and upper x or y limits of axis are locked."""
        if self._figure_settings is None:
            return False, False
        x, y = AXES_DIRECTIONS[self.figure.axes.index(axis)]
        direction = x if dim == "x" else y
        return (
            self._figure_settings.get_property(f"lock-min-{direction}"),
            self._figure_settings.get_property(f"lock-max-{direction}"),
        )

    def is_locked(self, ax, dim: str) -> bool:
        """Whether any x or y limit of ax is locked, preventing panning."""
        return any(self.locked_limits(ax, dim))

    def restore_locked_limits(self) -> None:
        """Reset all locked limits to their figure settings values."""
        settings = self._figure_settings
        for ax, (x, y) in zip(self.figure.axes, AXES_DIRECTIONS):
            for direction, get_lim, set_lim in (
                (x, ax.get_xlim, ax.set_xlim),
                (y, ax.get_ylim, ax.set_ylim),
            ):
                limits = list(get_lim())
                for i, prefix in enumerate(("min", "max")):
                    name = f"{prefix}-{direction}"
                    if settings.get_property(f"lock-{name}"):
                        limits[i] = settings.get_property(name)
                set_lim(limits)

    def begin_interaction(self, low_resolution: bool = True) -> None:
        """Draw cheaper frames until `end_interaction()`."""
        self._low_resolution = low_resolution
        self.figure.begin_interaction()

    def end_interaction(self) -> None:
        """Draw the full figure again."""
        self._low_resolution = False
        self.figure.end_interaction()

    # Overwritten function - do not change name
    def on_draw_event(self, widget, ctx) -> None:
        """Draw at a lower resolution during slow gestures."""
        if not self.figure.interacting:
            super().on_draw_event(widget, ctx)
            return
        start = time.perf_counter()
        if self._low_resolution and self._slow_frames \
                and self.get_scale_factor() > 1:
            self._draw_low_resolution(ctx)
        else:
            super().on_draw_event(widget, ctx)
        self._slow_frames = time.perf_counter() - start > _SLOW_FRAME

    def _draw_low_resolution(self, ctx) -> None:
        """Draw at one pixel per logical pixel and scale it up."""
        if self._idle_draw_id:
            GObject.source_remove(self._idle_draw_id)
            self._idle_draw_id = 0
        allocation = self.get_allocation()
        surface = cairo.ImageSurface(
            cairo.FORMAT_ARGB32,
            allocation.width,
            allocation.height,
        )
        context = cairo.Context(surface)
        self._renderer.set_context(context)
        Gtk.render_background(
            self.get_style_context(),
            context,
            allocation.x,
            allocation.y,
            allocation.width,
            allocation.height,
        )
        self.figure.draw(self._renderer)
        ctx.set_source_surface(surface, 0, 0)
        ctx.get_source().set_filter(cairo.FILTER_GOOD)
        ctx.paint()

    def _make_ticklabels_pickable(self) -> None:
        """Make all tick labels pickable."""
        for ax in self.figure.axes:
            for label in (ax.get_xticklabels() + ax.get_yticklabels()):
                label.set_picker(True)

    def handle_touch_update(self, controller: Gtk.GestureClick, _data) -> None:
        """
        Handle an update event for GtkGestureClick motion.

        This is needed for touch screen devices to handle gestures properly.
        """
        if not controller.get_point()[0]:  # If touch event
            coords = controller.get_bounding_box_center()
            x, y = coords.x, coords.y
            MouseEvent(
                "motion_notify_event",
                self,
                *self._mpl_coords((x, y)),
            )._process()

    def scroll_event(
        self,
        controller: Gtk.EventControllerScroll,
        dx: float,
        dy: float,
    ) -> None:
        """
        Handle scroll event.

        Updates only axes with independent coordinate systems to prevent uneven
        scaling:
        - X-limits: _axis and _top_left_axis (independent x ax.)
        - Y-limits: _axis, _right_axis, and _top_right_axis (independent y ax.)
        """
        self.begin_interaction()
        state = controller.get_current_event_state()
        if state & Gdk.ModifierType.CONTROL_MASK:
            self.zoom(1 / _SCROLL_SCALE if dy > 0 else _SCROLL_SCALE)
        else:
            if state & Gdk.ModifierType.SHIFT_MASK:
                dx, dy = dy, dx
            if controller.get_unit() == Gdk.ScrollUnit.WHEEL:
                dx *= 10
                dy *= 10

            for ax in [self.figure.axis, self.figure.top_left_axis]:
                if self.is_locked(ax, "x"):
                    continue
                xmin, xmax = ax.get_xlim()
                scale = Graphs.scale_from_string(ax.get_xscale())
                xmin, xmax = self._calculate_pan_values(xmin, xmax, scale, dx)
                ax.set_xlim(xmin, xmax)

            for ax in [
                self.figure.axis,
                self.figure.right_axis,
                self.figure.top_right_axis,
            ]:
                if self.is_locked(ax, "y"):
                    continue
                ymin, ymax = ax.get_ylim()
                scale = Graphs.scale_from_string(ax.get_yscale())
                ymin, ymax = self._calculate_pan_values(ymin, ymax, scale, -dy)
                ax.set_ylim(ymin, ymax)
        self._on_scroll_change()

    def _scroll_timeout_callback(self) -> bool:
        self._scroll_timeout_id = None
        self.toolbar.push_current()
        self.end_interaction()
        return False

    def _on_scroll_change(self, *_args) -> None:
        """Debounced scroll handler that pushes the view after a delay."""
        if self._scroll_timeout_id is not None:
            GObject.source_remove(self._scroll_timeout_id)
        self._scroll_timeout_id = \
            GObject.timeout_add(150, self._scroll_timeout_callback)

    def _on_scroll_end(self, *_args) -> None:
        """Push the view state at the end of the scroll gesture."""
        if self._scroll_timeout_id is not None:
            GObject.source_remove(self._scroll_timeout_id)
            self._scroll_timeout_id = None
        self.toolbar.push_current()
        self.end_interaction()

    def zoom_event(
        self,
        controller: Gtk.GestureZoom,
        scale: float,
    ) -> None:
        """Handle zoom event."""
        self.begin_interaction()
        coords = controller.get_bounding_box_center()
        x, y = coords.x, coords.y
        event = MouseEvent(
            "motion_notify_event",
            self,
            *self._mpl_coords((x, y)),
        )
        self._set_mouse_fraction(event)
        scale = 1 + 0.015 * (scale - 1)
        if scale > 5 or scale < 0.2:
            # Don't scale if ridiculous values are registered
            return
        self.zoom(scale)

    def end_zoom_event(self, controller: Gtk.GestureZoom, _sequence) -> None:
        """
        End the zoom event.

        Pushes the canvas to the stack, and emits a `release` signal cancel out
        registered touches from touchscreen devices.
        """
        coords = controller.get_bounding_box_center()
        x, y = coords.x, coords.y
        MouseEvent(
            "button_release_event",
            self,
            *self._mpl_coords((x, y)),
            1,
        )._process()
        self.toolbar.push_current()
        self.end_interaction()

    def enter_notify_event(
        self,
        controller: Gtk.EventControllerMotion,
        x: float,
        y: float,
    ) -> None:
        """Process pointer entry."""
        self.grab_focus()
        super().enter_notify_event(controller, x, y)

    def _set_mouse_fraction(self, event) -> None:
        """Set the mouse coordinate in terms of fraction of the canvas."""
        if event.inaxes is not None:
            xlim = self.figure.top_right_axis.get_xlim()
            ylim = self.figure.top_right_axis.get_ylim()
            self._xfrac = Graphs.get_fraction_at_value(
                event.xdata,
                xlim[0],
                xlim[1],
                self.figure.props.top_scale,
            )
            self._yfrac = Graphs.get_fraction_at_value(
                event.ydata,
                ylim[0],
                ylim[1],
                self.figure.props.right_scale,
            )
        else:
            self._xfrac, self._yfrac = None, None

    def zoom(self, scaling: float = 1.25, respect_mouse: bool = True) -> None:
        """
        Zoom with given scaling.

        Update all axes' limits in respect to the current mouse position,
        updates only axes with independent coordinate systems to prevent uneven
        scaling:
        - X-limits: _axis and _top_left_axis (independent x-ax.)
        - Y-limits: _axis, _right_axis, and _top_right_axis (independent y-ax.)
        """
        if not respect_mouse:
            self._xfrac, self._yfrac = 0.5, 0.5
        if self._xfrac is None or self._yfrac is None:
            return

        for ax in [self.figure.axis, self.figure.top_left_axis]:
            self._zoom_axis(ax, "x", self._xfrac, scaling)
        for ax in [
            self.figure.axis,
            self.figure.right_axis,
            self.figure.top_right_axis,
        ]:
            self._zoom_axis(ax, "y", self._yfrac, scaling)

        self.queue_draw()

    def _zoom_axis(self, ax, dim: str, fraction: float, scaling: float):
        """Zoom the x or y axis, keeping locked limits in place."""
        min_locked, max_locked = self.locked_limits(ax, dim)
        if min_locked and max_locked:
            return
        # Zoom towards a locked limit
        if min_locked or max_locked:
            fraction = 0 if min_locked else 1

        if dim == "x":
            get_lim, set_lim, scale = ax.get_xlim, ax.set_xlim, ax.get_xscale()
        else:
            get_lim, set_lim, scale = ax.get_ylim, ax.set_ylim, ax.get_yscale()
        current = get_lim()
        new_min, new_max = self._calculate_zoomed_values(
            fraction,
            Graphs.scale_from_string(scale),
            current,
            scaling,
        )
        set_lim(
            current[0] if min_locked else new_min,
            current[1] if max_locked else new_max,
        )

    @staticmethod
    def _calculate_pan_values(
        current_min: float,
        current_max: float,
        scale: Graphs.Scale,
        panspeed: float,
    ) -> tuple[float, float]:
        """Calculate axis values required for panning."""
        pan_scale = 0.003

        value1 = Graphs.get_value_at_fraction(
            panspeed * pan_scale,
            current_min,
            current_max,
            scale,
        )
        value2 = Graphs.get_value_at_fraction(
            1 + panspeed * pan_scale,
            current_min,
            current_max,
            scale,
        )

        if scale == Graphs.Scale.INVERSE:
            return _stop_at_infinity(
                (current_min, current_max),
                (value2, value1),
                keep_length=True,
            )

        return value1, value2

    @staticmethod
    def _calculate_zoomed_values(
        fraction: float,
        scale: Graphs.Scale,
        limit: float,
        zoom_factor: float,
    ) -> tuple[float, float]:
        """
        Calculate zoomed values.

        Calculates the coordinates of the canvas after a zoom gesture
        has  been ezoomed.
        """
        min_, max_ = limit[0], limit[1]
        value1 = Graphs.get_value_at_fraction(
            fraction - fraction / zoom_factor,
            min_,
            max_,
            scale,
        )
        value2 = Graphs.get_value_at_fraction(
            fraction + (1 - fraction) / zoom_factor,
            min_,
            max_,
            scale,
        )
        if scale == Graphs.Scale.INVERSE:
            return _stop_at_infinity(
                limit, (value2, value1), keep_length=False,
            )
        return value1, value2

    def _on_resize(self, widget, width, height) -> None:
        """Handle the legend update on window resizes."""
        self.resize_event(widget, width, height)
        self.figure.update_legend()

    def _on_pick(self, event) -> None:
        """Emit edit-request signal for picked label, tick or title."""
        artist = event.artist

        if not hasattr(artist, "id"):
            artist.id = self._determine_figure_setting(artist)

        self.emit("edit_request", artist.id)

    def _determine_figure_setting(self, artist) -> str:
        """
        Determine the figure settings to be used on the tick after pick event.

        Determines the artist's position to generate an artist id that matches
        with the appropriate limits-widget figure_settings.

        The artist position is a tuple where one element is an integer (0 or 1)
        indicating the axis side, and the other is a numpy float indicating the
        value of the clicked tick.
        The position of the integer determines the axis:
        - Integer at index 0: X-axis (0=left, 1=right)
        - Integer at index 1: Y-axis (0=bottom, 1=top)
        """
        artist_position = artist.get_position()

        # X axis
        if isinstance(artist_position[0], int):
            position, label_value = artist_position
            side = "left" if position == 0 else "right"

        # Y-axis
        elif isinstance(artist_position[1], int):
            label_value, position = artist_position
            side = "bottom" if position == 0 else "top"

        min_val = self.figure.get_property(f"min_{side}")
        max_val = self.figure.get_property(f"max_{side}")
        midpoint = (min_val + max_val) / 2
        position_type = "max" if label_value > midpoint else "min"

        return f"{position_type}_{side}"

    # Overwritten function - do not change name
    def _post_draw(self, _widget, context) -> None:
        """Allow custom rendering extensions."""
        if self._rubberband_rect is not None:
            self._draw_rubberband(context)

    def _draw_rubberband(self, ctx) -> None:
        """
        Implement custom rubberband.

        Draw a rubberband matching libadwaitas style, where `_rubberband_rect`
        is set.
        """
        radius = 6
        x0, y0, width, height = (
            dim / self.device_pixel_ratio for dim in self._rubberband_rect
        )
        x1 = x0 + width
        y1 = y0 + height

        if x1 < x0:
            x0, x1 = x1, x0
        if y1 < y0:
            y0, y1 = y1, y0

        degrees = math.pi / 180

        ctx.new_sub_path()
        ctx.arc(x1 - radius, y0 + radius, radius, -90 * degrees, 0 * degrees)
        ctx.arc(x1 - radius, y1 - radius, radius, 0 * degrees, 90 * degrees)
        ctx.arc(x0 + radius, y1 - radius, radius, 90 * degrees, 180 * degrees)
        ctx.arc(x0 + radius, y0 + radius, radius, 180 * degrees, 270 * degrees)
        ctx.close_path()

        ctx.set_line_width(1)
        ctx.set_source_rgba(*self.rubberband_fill_color)
        ctx.fill_preserve()
        ctx.set_source_rgba(*self.rubberband_edge_color)
        ctx.stroke()

    def _on_mode_change(self, *_args) -> None:
        highlight_enabled = self.props.mode == Graphs.Mode.SELECT
        self.highlight.set_active(highlight_enabled)
        self.highlight.set_visible(highlight_enabled)
        self.queue_draw()


class _DummyToolbar(NavigationToolbar2):
    """Custom Toolbar implementation."""

    # Overwritten function - do not change name
    def _zoom_pan_handler(self, event) -> None:
        mode = self.canvas.props.mode
        if event.button == 2:
            event.button = 1
            mode = Graphs.Mode.PAN
        elif event.button != 1:
            return
        if mode == Graphs.Mode.PAN:
            if event.name == "button_press_event":
                if not self._grab_legend(event):
                    self.press_pan(event)
                    if self._pan_info is not None:
                        self.canvas.begin_interaction()
            elif event.name == "button_release_event":
                self._drop_legend()
                self.release_pan(event)
                self.canvas.end_interaction()
        elif mode == Graphs.Mode.ZOOM:
            if event.name == "button_press_event":
                self.press_zoom(event)
                if self._zoom_info is not None:
                    self.canvas.begin_interaction(low_resolution=False)
            elif event.name == "button_release_event":
                self.release_zoom(event)
                self.canvas.end_interaction()

    # Overwritten function - do not change name
    def _update_cursor(self, event) -> None:
        mode = self.canvas.props.mode
        if event.inaxes and event.inaxes.get_navigate():
            if mode == Graphs.Mode.PAN and \
                    self._last_cursor != tools.Cursors.MOVE:
                self.canvas.set_cursor(tools.Cursors.MOVE)
                self._last_cursor = tools.Cursors.MOVE
            elif mode == Graphs.Mode.ZOOM and \
                    self._last_cursor != tools.Cursors.SELECT_REGION:
                self.canvas.set_cursor(tools.Cursors.SELECT_REGION)
                self._last_cursor = tools.Cursors.SELECT_REGION
        elif self._last_cursor != tools.Cursors.POINTER:
            self.canvas.set_cursor(tools.Cursors.POINTER)
            self._last_cursor = tools.Cursors.POINTER

    @staticmethod
    def _in_direction_of(limits, current, scale) -> list:
        """Sort limits, descending if the current limits are."""
        if scale == "inverse":
            limits = _stop_at_infinity(current, limits, keep_length=True)
        return sorted(limits, reverse=current[0] > current[1])

    # Overwritten function - do not change name
    def drag_pan(self, event) -> None:
        """Handle dragging in pan/zoom mode."""
        for ax in self._pan_info.axes:
            # Using the recorded button at the press is safer than the current
            # button, as multiple buttons can get pressed during motion.
            # Use custom drag_pan that maxes sure limits are set in right order
            # even on inverted scale
            points = ax._get_pan_points(
                self._pan_info.button,
                event.key,
                event.x,
                event.y,
            )
            if points is None:
                continue
            # Sort limits so this works with inverted scaling
            if not self.canvas.is_locked(ax, "x"):
                ax.set_xlim(self._in_direction_of(
                    points[:, 0], ax.get_xlim(), ax.get_xscale(),
                ))
            if not self.canvas.is_locked(ax, "y"):
                ax.set_ylim(self._in_direction_of(
                    points[:, 1], ax.get_ylim(), ax.get_yscale(),
                ))
        self.canvas.draw_idle()

    _legend_drag = None

    def _grab_legend(self, event) -> bool:
        figure = self.canvas.figure
        legend = figure.get_draggable_legend()
        if legend is None or not legend.contains(event)[0]:
            return False
        x0, y0 = legend.get_window_extent().p0
        dx, dy = event.x - x0, event.y - y0
        motion_id = self.canvas.mpl_connect(
            "motion_notify_event",
            lambda e: figure.move_legend(e.x - dx, e.y - dy),
        )
        self._legend_drag = (
            motion_id, figure.props.legend_x, figure.props.legend_y,
        )
        return True

    def _drop_legend(self) -> None:
        if self._legend_drag is None:
            return
        motion_id, x, y = self._legend_drag
        self._legend_drag = None
        self.canvas.mpl_disconnect(motion_id)
        figure = self.canvas.figure
        if (x, y) != (figure.props.legend_x, figure.props.legend_y):
            figure.notify("legend-x")
            figure.notify("legend-y")
            self.canvas.emit("legend_moved")

    # Overwritten function - do not change name
    def draw_rubberband(self, _event, x0, y0, x1, y1) -> None:
        self.canvas._rubberband_rect = [
            int(val) for val in
            (x0, self.canvas.figure.bbox.height - y0, x1 - x0, y0 - y1)
        ]
        self.canvas.queue_draw()

    # Overwritten function - do not change name
    def remove_rubberband(self) -> None:
        self.canvas._rubberband_rect = None
        self.canvas.queue_draw()

    _zooming = False

    # Overwritten function - do not change name
    def release_zoom(self, event) -> None:
        """Finish rubberband zooming."""
        self._zooming = True
        super().release_zoom(event)
        self._zooming = False

    # Overwritten function - do not change name
    def push_current(self, *_args) -> None:
        """Use custom functionality for the view clipboard."""
        if self._zooming:
            self.canvas.restore_locked_limits()
        self.canvas.highlight.load(self.canvas)
        for direction in ("bottom", "left", "top", "right"):
            self.canvas.figure.notify(f"min-{direction}")
            self.canvas.figure.notify(f"max-{direction}")
        self.canvas.emit("view_changed")

    # Overwritten function - do not change name
    def save_figure(self) -> None:
        pass


class _Highlight(SpanSelector):

    def __init__(self, canvas: Canvas):
        super().__init__(
            canvas.figure.top_right_axis,
            lambda _x,
            _y: self.apply(canvas),
            "horizontal",
            useblit=False,
            props={
                "facecolor": canvas.rubberband_fill_color,
                "edgecolor": canvas.rubberband_edge_color,
                "linewidth": 1,
            },
            handle_props={"linewidth": 0},
            interactive=True,
            drag_from_anywhere=True,
        )
        canvas.figure.top_right_axis.callbacks.connect(
            "xlim_changed",
            lambda _x: self.load(canvas),
        )
        self.load(canvas)

    def load(self, canvas: Canvas) -> None:
        xmin, xmax = canvas.figure.top_left_axis.get_xlim()
        scale = canvas.figure.props.top_scale
        self.extents = (
            Graphs.get_value_at_fraction(
                canvas.get_min_selected(),
                xmin,
                xmax,
                scale,
            ),
            Graphs.get_value_at_fraction(
                canvas.get_max_selected(),
                xmin,
                xmax,
                scale,
            ),
        )

    def apply(self, canvas: Canvas) -> None:
        xmin, xmax = canvas.figure.top_left_axis.get_xlim()
        low, high = self.extents
        self.extents = max(xmin, low), min(xmax, high)

        for prefix, value in zip(["min_", "max_"], self.extents):
            canvas.set_property(
                prefix + "selected",
                Graphs.get_fraction_at_value(
                    value,
                    xmin,
                    xmax,
                    canvas.figure.props.top_scale,
                ),
            )
