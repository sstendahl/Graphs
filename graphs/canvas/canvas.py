# SPDX-License-Identifier: GPL-3.0-or-later
"""
Custom canvas implementation.

Acts as an interface between matplotlib and GObject and contains a custom
implementation of a `SpanSelector` as well as a dummy toolbar used for
interactive navigation in conjunction with graphs-specific structures.
"""
import math

from gi.repository import Adw, GLib, GObject, Gdk, Gio, Graphs, Gtk

from graphs import fonts
from graphs.canvas.figure import AXES_DIRECTIONS, Figure

from matplotlib import backend_tools as tools
from matplotlib.backend_bases import (
    FigureCanvasBase,
    MouseEvent,
    NavigationToolbar2,
)
from matplotlib.backends.backend_cairo import RendererCairo
from matplotlib.backends.backend_gtk4cairo import FigureCanvas
from matplotlib.widgets import SpanSelector

_ZOOM_ANIMATION_DURATION = 200
_ZOOM_FACTOR_SCROLL_WHEEL = 1.3
_ZOOM_FACTOR_SCROLL_SURFACE = 1.005
_WHEEL_STEP = 0.03
_INFINITY_MARGIN = 1e-3
_DECELERATION_FRICTION = 4
_VELOCITY_ACCUMULATION_FLOOR = 0.33
_VELOCITY_ACCUMULATION_CEIL = 1.0
_VELOCITY_ACCUMULATION_MAX = 6.0
_MAGIC_SCROLL_FACTOR = 2.5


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


class _KineticScrolling:
    """GtkKineticScrolling, without overshooting."""

    def __init__(self, frame_time: int, initial_velocity: float):
        self.phase = "decelerating"
        self.c1 = initial_velocity / _DECELERATION_FRICTION
        self.c2 = -initial_velocity / _DECELERATION_FRICTION
        self.position = 0
        self.velocity = initial_velocity
        self.t = frame_time

    def tick(self, frame_time: int) -> bool:
        """Update position and velocity, return whether still moving."""
        t = (frame_time - self.t) / GLib.USEC_PER_SEC
        if self.phase == "decelerating":
            exp_part = math.exp(-_DECELERATION_FRICTION * t)
            self.position = self.c1 + self.c2 * exp_part
            self.velocity = -_DECELERATION_FRICTION * self.c2 * exp_part
            if abs(self.velocity) < 0.1:
                self.stop()
        return self.phase != "finished"

    def stop(self) -> None:
        """Stop decelerating, keeping the velocity."""
        self.phase = "finished"


def _accumulate_velocity(scrolling, current_time: int,
                         velocity: float) -> float:
    """Add the velocity of the previous swipe, as GtkScrolledWindow."""
    if scrolling is None:
        return velocity
    scrolling.tick(current_time)
    last_velocity = scrolling.velocity
    if last_velocity != 0 and (velocity >= 0) == (last_velocity >= 0) \
            and abs(velocity) >= \
            abs(last_velocity) * _VELOCITY_ACCUMULATION_FLOOR:
        min_velocity = last_velocity * _VELOCITY_ACCUMULATION_FLOOR
        max_velocity = last_velocity * _VELOCITY_ACCUMULATION_CEIL
        accumulation_multiplier = \
            (velocity - min_velocity) / (max_velocity - min_velocity)
        velocity += last_velocity * min(
            accumulation_multiplier,
            _VELOCITY_ACCUMULATION_MAX,
        )
    return velocity


class _Renderer(RendererCairo):
    """Renderer that draws text with the fonts GTK uses."""

    def _set_font(self, ctx, font) -> None:
        size = self.points_to_pixels(font.get_size_in_points())
        ctx.set_scaled_font(fonts.get_screen_font(font, size))

    def draw_text(self, gc, x, y, s, prop, angle, ismath=False, mtext=None):
        """Draw text, with math drawn by matplotlib."""
        if ismath:
            super().draw_text(gc, x, y, s, prop, angle, ismath, mtext)
            return
        ctx = gc.ctx
        ctx.save()
        ctx.new_path()
        ctx.move_to(x, y)
        ctx.rotate(math.radians(-angle))
        self._set_font(ctx, prop)
        ctx.show_text(s)
        ctx.restore()

    def get_text_width_height_descent(self, s, prop, ismath):
        """Measure text, with math measured by matplotlib."""
        if ismath:
            return super().get_text_width_height_descent(s, prop, ismath)
        ctx = self.text_ctx
        ctx.save()
        self._set_font(ctx, prop)
        y_bearing, width, height = ctx.text_extents(s)[1:4]
        ctx.restore()
        return width, height, height + y_bearing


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

        self.connect("notify::scale-factor", self._update_device_pixel_ratio)
        self.connect("resize", self._on_resize)
        self.connect("notify::parent", self._on_parent_change)

        # Handle stuff only used if the canvas is interactive
        if interactive:
            self._setup_interactive()

    @property
    def _renderer(self) -> _Renderer:
        if not hasattr(self, "_cached_renderer"):
            self._cached_renderer = _Renderer(self.figure.dpi)
        return self._cached_renderer

    def _setup_interactive(self):
        self._xfrac, self._yfrac = None, None
        self.mpl_connect("pick_event", self._on_pick)
        self.mpl_connect("motion_notify_event", self._set_mouse_fraction)
        self._make_ticklabels_pickable()

        # Reference is created by the toolbar itself
        _DummyToolbar(self)

        click = Gtk.GestureClick()
        click.set_button(0)  # All buttons.
        click.connect("pressed", self._on_press)
        click.connect("pressed", self.button_press_event)
        click.connect("update", self.handle_touch_update)
        click.connect("released", self._flush_touch_update)
        click.connect("released", self.button_release_event)
        click.connect("cancel", lambda *_args: self.figure.end_interaction())
        self.add_controller(click)

        self._touch_update = None
        self._touch_update_id = 0
        self._deceleration_id = 0
        self._deceleration_stop = None
        self._hscrolling, self._vscrolling = None, None
        self._drag_start = None
        self._swipe_velocity = (0, 0)

        swipe = Gtk.GestureSwipe(touch_only=True)
        swipe.connect("swipe", self._swipe_cb)
        self.add_controller(swipe)

        motion = Gtk.EventControllerMotion()
        motion.connect("motion", self.motion_notify_event)
        motion.connect("enter", self.enter_notify_event)
        motion.connect("leave", self.leave_notify_event)
        self.add_controller(motion)

        scroll = Gtk.EventControllerScroll.new(
            Gtk.EventControllerScrollFlags.BOTH_AXES
            | Gtk.EventControllerScrollFlags.KINETIC,
        )
        self._scroll_timeout_id = None
        scroll.connect("scroll-begin", self._stop_kinetic_scrolling_cb)
        scroll.connect("scroll", self.scroll_event)
        scroll.connect("scroll-end", self._on_scroll_end)
        scroll.connect("decelerate", self._scroll_controller_decelerate)
        self.add_controller(scroll)

        self._zoom_target = 1
        self._zoom_start = None
        self._zoom_animation = Adw.TimedAnimation(
            widget=self,
            duration=_ZOOM_ANIMATION_DURATION,
            target=Adw.CallbackAnimationTarget.new(self._zoom_animation_cb),
        )
        self._zoom_animation.connect("done", self._zoom_animation_done)

        self._pinch = None
        zoom = Gtk.GestureZoom.new()
        zoom.connect("begin", self._on_zoom_begin)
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
        if self._pinch is None and not controller.get_point()[0]:  # Touch
            coords = controller.get_bounding_box_center()
            x, y = coords.x, coords.y
            if self._drag_start is not None:
                start_x, start_y = self._drag_start
                if not self.drag_check_threshold(
                        round(start_x), round(start_y), round(x), round(y)):
                    return
                self._drag_start = None
            self._queue_touch_update(lambda: MouseEvent(
                "motion_notify_event",
                self,
                *self._mpl_coords((x, y)),
            )._process())

    def _queue_touch_update(self, update) -> None:
        """Only handle the last touch update of each frame."""
        self._touch_update = update
        if self._touch_update_id == 0:
            self._touch_update_id = \
                self.add_tick_callback(self._touch_update_cb)

    def _touch_update_cb(self, *_args) -> bool:
        self._touch_update_id = 0
        self._flush_touch_update()
        self.queue_draw()
        return GLib.SOURCE_REMOVE

    def _flush_touch_update(self, *_args) -> None:
        if self._touch_update_id != 0:
            self.remove_tick_callback(self._touch_update_id)
            self._touch_update_id = 0
        if self._touch_update is not None:
            update = self._touch_update
            self._touch_update = None
            update()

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
        self._cancel_deceleration()
        state = controller.get_current_event_state()
        zoom = state & Gdk.ModifierType.CONTROL_MASK
        if zoom:
            if controller.get_unit() == Gdk.ScrollUnit.WHEEL:
                zoom_factor = _ZOOM_FACTOR_SCROLL_WHEEL**-dy
                animated = abs(dy) >= 1
            else:
                zoom_factor = _ZOOM_FACTOR_SCROLL_SURFACE**-dy
                animated = False
            if animated:
                self.figure.begin_interaction()
                self._zoom_to(zoom_factor)
                return
        self._finish_zoom_animation()
        self.figure.begin_interaction()
        if zoom:
            self.zoom(zoom_factor)
        else:
            if state & Gdk.ModifierType.SHIFT_MASK:
                dx, dy = dy, dx
            if controller.get_unit() == Gdk.ScrollUnit.WHEEL:
                self._pan_fraction(dx * _WHEEL_STEP, dy * _WHEEL_STEP)
            else:
                self._scroll_pan(dx, dy)
        self._on_scroll_change()

    def _scroll_pan(self, dx: float, dy: float) -> None:
        """Pan by a touchpad scroll distance, moving with the fingers."""
        bbox = self.figure.axis.bbox
        ratio = self.device_pixel_ratio * _MAGIC_SCROLL_FACTOR
        self._pan_fraction(dx * ratio / bbox.width, dy * ratio / bbox.height)

    def _pan_fraction(self, dx: float, dy: float) -> None:
        """Pan by a fraction of the axes."""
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

    def _stop_kinetic_scrolling_cb(self, *_args) -> None:
        for scrolling in (self._hscrolling, self._vscrolling):
            if scrolling is not None:
                scrolling.stop()

    def _scroll_controller_decelerate(
        self,
        controller: Gtk.EventControllerScroll,
        initial_vel_x: float,
        initial_vel_y: float,
    ) -> None:
        """Keep scrolling after a touchpad swipe."""
        state = controller.get_current_event_state()
        if state & Gdk.ModifierType.CONTROL_MASK:
            return
        if state & Gdk.ModifierType.SHIFT_MASK:
            initial_vel_x, initial_vel_y = initial_vel_y, initial_vel_x
        if controller.get_unit() == Gdk.ScrollUnit.WHEEL:
            def move(dx, dy):
                self._pan_fraction(dx * _WHEEL_STEP, dy * _WHEEL_STEP)
        else:
            move = self._scroll_pan
        self._decelerate(
            initial_vel_x,
            initial_vel_y,
            move,
            self.toolbar.push_current,
        )

    def _on_press(self, _gesture, _n_press, x: float, y: float) -> None:
        self._finish_zoom_animation()
        self._swipe_velocity = (0, 0)
        self._drag_start = (x, y) if self.props.mode == Graphs.Mode.PAN \
            else None
        self._cancel_deceleration()

    def _swipe_cb(self, _gesture, x_velocity: float, y_velocity: float):
        self._swipe_velocity = (x_velocity, y_velocity)

    def fling_pan(self, event) -> bool:
        """Keep panning after a touch swipe."""
        x_velocity, y_velocity = self._swipe_velocity
        self._swipe_velocity = (0, 0)
        if self.toolbar._pan_info is None:
            return False
        x, y = event.x, event.y

        def move(dx, dy):
            nonlocal x, y
            x, y = x + dx, y + dy
            motion = MouseEvent("motion_notify_event", self, x, y)
            self.toolbar.drag_pan(motion)

        ratio = self.device_pixel_ratio
        return self._decelerate(
            x_velocity * ratio,
            -y_velocity * ratio,
            move,
            lambda: self.toolbar.release_pan(event),
        )

    def _decelerate(self, x_velocity: float, y_velocity: float,
                    move, stop) -> bool:
        """Start a deceleration unless one is running, as GTK."""
        fig = self.figure
        if all(self.is_locked(ax, "x")
               for ax in (fig.axis, fig.top_left_axis)):
            x_velocity = 0
        if all(self.is_locked(ax, "y")
               for ax in (fig.axis, fig.right_axis, fig.top_right_axis)):
            y_velocity = 0
        if x_velocity == 0 and y_velocity == 0:
            self._hscrolling, self._vscrolling = None, None
            return False
        if self._deceleration_id != 0:
            return False
        self._start_deceleration(x_velocity, y_velocity, move, stop)
        return True

    def _start_deceleration(self, x_velocity: float, y_velocity: float,
                            move, stop) -> None:
        """Move with decaying velocities, calling `stop` at the end."""
        current_time = self.get_frame_clock().get_frame_time()
        x_velocity = _accumulate_velocity(
            self._hscrolling, current_time, x_velocity,
        )
        y_velocity = _accumulate_velocity(
            self._vscrolling, current_time, y_velocity,
        )
        self._hscrolling = None if x_velocity == 0 \
            else _KineticScrolling(current_time, x_velocity)
        self._vscrolling = None if y_velocity == 0 \
            else _KineticScrolling(current_time, y_velocity)
        self.figure.begin_interaction()
        last_position = [0, 0]

        def deceleration_cb(_widget, frame_clock) -> bool:
            current_time = frame_clock.get_frame_time()
            position = list(last_position)
            retval = False
            for i, scrolling in enumerate(
                    (self._hscrolling, self._vscrolling)):
                if scrolling is not None and scrolling.tick(current_time):
                    position[i] = scrolling.position
                    retval = True
            if not retval:
                self._cancel_deceleration()
                return False
            move(position[0] - last_position[0],
                 position[1] - last_position[1])
            last_position[:] = position
            self.queue_draw()
            return True

        self._deceleration_id = self.add_tick_callback(deceleration_cb)
        self._deceleration_stop = stop

    def _cancel_deceleration(self) -> None:
        if self._deceleration_id == 0:
            return
        self.remove_tick_callback(self._deceleration_id)
        self._deceleration_id = 0
        self._deceleration_stop()
        self.figure.end_interaction()

    def _scroll_timeout_callback(self) -> bool:
        self._scroll_timeout_id = None
        self.toolbar.push_current()
        self.figure.end_interaction()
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
        if self._deceleration_id != 0:
            return
        self.toolbar.push_current()
        self.figure.end_interaction()

    def _pinch_center(self, x: float, y: float) -> tuple:
        """Get the center of the fingers as a fraction of the axes."""
        x, y = self._mpl_coords((x, y))
        bbox = self.figure.axis.bbox
        return (x - bbox.x0) / bbox.width, (y - bbox.y0) / bbox.height

    def _on_zoom_begin(self, controller: Gtk.GestureZoom, _sequence) -> None:
        self._flush_touch_update()
        self._finish_zoom_animation()
        self._cancel_deceleration()
        self.figure.begin_interaction()
        limits = [(ax.get_xlim(), ax.get_ylim()) for ax in self.figure.axes]
        coords = controller.get_bounding_box_center()
        self._pinch = self._pinch_center(coords.x, coords.y), limits

    def zoom_event(
        self,
        controller: Gtk.GestureZoom,
        scale: float,
    ) -> None:
        """Zoom and pan so the plot stays under the fingers."""
        if self._pinch is None or scale <= 0:
            return
        coords = controller.get_bounding_box_center()
        x, y = coords.x, coords.y
        self._queue_touch_update(lambda: self._pinch_zoom(scale, x, y))

    def _pinch_zoom(self, scale: float, x: float, y: float) -> None:
        (x_start, y_start), limits = self._pinch
        x, y = self._pinch_center(x, y)
        start = dict(zip(self.figure.axes, limits))
        for ax in [self.figure.axis, self.figure.top_left_axis]:
            self._zoom_axis(ax, "x", x_start, scale, x, start[ax][0])
        for ax in [
            self.figure.axis,
            self.figure.right_axis,
            self.figure.top_right_axis,
        ]:
            self._zoom_axis(ax, "y", y_start, scale, y, start[ax][1])

    def end_zoom_event(self, controller: Gtk.GestureZoom, _sequence) -> None:
        """
        End the zoom event.

        Pushes the canvas to the stack, and emits a `release` signal cancel out
        registered touches from touchscreen devices.
        """
        self._flush_touch_update()
        self._pinch = None
        coords = controller.get_bounding_box_center()
        x, y = coords.x, coords.y
        MouseEvent(
            "button_release_event",
            self,
            *self._mpl_coords((x, y)),
            1,
        )._process()
        self.toolbar.push_current()
        self.figure.end_interaction()

    def enter_notify_event(
        self,
        controller: Gtk.EventControllerMotion,
        x: float,
        y: float,
    ) -> None:
        """Process pointer entry."""
        self.grab_focus()
        super().enter_notify_event(controller, x, y)

    def leave_notify_event(self, controller) -> None:
        """Process pointer exit."""
        self._xfrac, self._yfrac = None, None
        super().leave_notify_event(controller)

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

    def zoom(self, scaling: float = 1.25) -> None:
        """
        Zoom with given scaling.

        Update all axes' limits in respect to the current mouse position,
        updates only axes with independent coordinate systems to prevent uneven
        scaling:
        - X-limits: _axis and _top_left_axis (independent x-ax.)
        - Y-limits: _axis, _right_axis, and _top_right_axis (independent y-ax.)
        """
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

    def _zoom_axis(
        self,
        ax,
        dim: str,
        fraction: float,
        scaling: float,
        target: float = None,
        current: tuple = None,
    ):
        """
        Zoom the x or y axis, keeping locked limits in place.

        The value at `fraction` of the `current` limits ends up at `target`.
        """
        min_locked, max_locked = self.locked_limits(ax, dim)
        if min_locked and max_locked:
            return
        # Zoom towards a locked limit
        if min_locked or max_locked:
            fraction = target = 0 if min_locked else 1

        if dim == "x":
            get_lim, set_lim, scale = ax.get_xlim, ax.set_xlim, ax.get_xscale()
        else:
            get_lim, set_lim, scale = ax.get_ylim, ax.set_ylim, ax.get_yscale()
        if current is None:
            current = get_lim()
        new_min, new_max = self._calculate_zoomed_values(
            fraction,
            Graphs.scale_from_string(scale),
            current,
            scaling,
            target,
        )
        set_lim(
            current[0] if min_locked else new_min,
            current[1] if max_locked else new_max,
        )

    def zoom_step(self, steps: int) -> None:
        """Zoom in or out with an animation."""
        self._cancel_deceleration()
        self.figure.begin_interaction()
        center = self._xfrac is None or self._yfrac is None
        self._zoom_to(1.5**steps, center)

    def _zoom_to(self, zoom_factor: float, center: bool = False) -> None:
        """Zoom with an animation, towards the mouse or the center."""
        animation = self._zoom_animation
        if animation.get_state() == Adw.AnimationState.PLAYING:
            animation.set_value_from(animation.get_value())
        else:
            point = (0.5, 0.5) if center else (self._xfrac, self._yfrac)
            if None in point:
                self.figure.end_interaction()
                return
            limits = [
                (ax.get_xlim(), ax.get_ylim()) for ax in self.figure.axes
            ]
            self._zoom_start = point, limits
            self._zoom_target = 1
            animation.set_value_from(1)
        self._zoom_target *= zoom_factor
        animation.set_value_to(self._zoom_target)
        animation.play()

    def _zoom_animation_cb(self, value: float) -> None:
        (x, y), limits = self._zoom_start
        start = dict(zip(self.figure.axes, limits))
        for ax in [self.figure.axis, self.figure.top_left_axis]:
            self._zoom_axis(ax, "x", x, value, current=start[ax][0])
        for ax in [
            self.figure.axis,
            self.figure.right_axis,
            self.figure.top_right_axis,
        ]:
            self._zoom_axis(ax, "y", y, value, current=start[ax][1])
        self.queue_draw()

    def _zoom_animation_done(self, *_args) -> None:
        self._zoom_start = None
        self.toolbar.push_current()
        self.figure.end_interaction()

    def _finish_zoom_animation(self) -> None:
        if self._zoom_animation.get_state() == Adw.AnimationState.PLAYING:
            self._zoom_animation.skip()

    @staticmethod
    def _calculate_pan_values(
        current_min: float,
        current_max: float,
        scale: Graphs.Scale,
        fraction: float,
    ) -> tuple[float, float]:
        """Calculate axis values required for panning."""
        if scale == Graphs.Scale.SQUAREROOT:
            # Stop at zero, keeping the length
            low, high = (math.sqrt(max(0, value))
                         for value in (current_min, current_max))
            shift = max(fraction * (high - low), -min(low, high))
            return (low + shift)**2, (high + shift)**2

        value1 = Graphs.get_value_at_fraction(
            fraction,
            current_min,
            current_max,
            scale,
        )
        value2 = Graphs.get_value_at_fraction(
            1 + fraction,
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
        target: float = None,
    ) -> tuple[float, float]:
        """
        Calculate zoomed values.

        Calculates the coordinates of the canvas after a zoom gesture
        has  been ezoomed. The value at `fraction` ends up at `target`.
        """
        if target is None:
            target = fraction
        min_, max_ = limit[0], limit[1]
        value1 = Graphs.get_value_at_fraction(
            fraction - target / zoom_factor,
            min_,
            max_,
            scale,
        )
        value2 = Graphs.get_value_at_fraction(
            fraction + (1 - target) / zoom_factor,
            min_,
            max_,
            scale,
        )
        if scale == Graphs.Scale.INVERSE:
            return _stop_at_infinity(
                limit, (value2, value1), keep_length=False,
            )
        return value1, value2

    def _on_parent_change(self, *_args) -> None:
        """Release the canvas once removed, as GTK keeps it alive otherwise."""
        if self.get_parent() is not None:
            return
        for controller in list(self.observe_controllers()):
            self.remove_controller(controller)
        self.set_draw_func(None)
        if hasattr(self, "_zoom_animation"):
            self._finish_zoom_animation()
            self._zoom_animation = None
            self._flush_touch_update()
            self._cancel_deceleration()
        self.figure.detach()
        self.props.figure = None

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
                        self.canvas.figure.begin_interaction()
            elif event.name == "button_release_event":
                self._drop_legend()
                if not self.canvas.fling_pan(event):
                    self.release_pan(event)
                    self.canvas.figure.end_interaction()
        elif mode == Graphs.Mode.ZOOM:
            if event.name == "button_press_event":
                self.press_zoom(event)
                if self._zoom_info is not None:
                    self.canvas.figure.begin_interaction()
            elif event.name == "button_release_event":
                self.release_zoom(event)
                self.canvas.figure.end_interaction()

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

    def _pan_limits(self, ax, dim: str, limits, event) -> list:
        """Get the limits of a pan, sorted like the current ones."""
        if dim == "x":
            current, scale = ax.get_xlim(), ax.get_xscale()
        else:
            current, scale = ax.get_ylim(), ax.get_yscale()
        if scale == "inverse":
            limits = _stop_at_infinity(current, limits, keep_length=True)
        elif scale == "squareroot":
            # The inverse transform mirrors values past zero
            start = ax._pan_start
            if dim == "x":
                lim = start.lim.intervalx
                moved = (event.x - start.x) / start.bbox.width
            else:
                lim = start.lim.intervaly
                moved = (event.y - start.y) / start.bbox.height
            limits = self.canvas._calculate_pan_values(
                *lim, Graphs.Scale.SQUAREROOT, -moved,
            )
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
                ax.set_xlim(self._pan_limits(ax, "x", points[:, 0], event))
            if not self.canvas.is_locked(ax, "y"):
                ax.set_ylim(self._pan_limits(ax, "y", points[:, 1], event))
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
