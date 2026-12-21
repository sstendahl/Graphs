# SPDX-License-Identifier: GPL-3.0-or-later
"""
Custom figure implementation.

Acts as an interface between matplotlib and GObject.
"""
import contextlib
import logging

from gi.repository import GObject, Gio, Graphs

from graphs import fonts
from graphs.canvas import artist, scales

from matplotlib import dates, figure, pyplot
from matplotlib.font_manager import FontProperties


AXES_DIRECTIONS = (
    ("bottom", "left"),  # axis
    ("top", "left"),  # top_left_axis
    ("bottom", "right"),  # right_axis
    ("top", "right"),  # top_right_axis
)


def _ellipsize(text: str, max_chars: int) -> str:
    """Truncate text with an ellipsis."""
    return (text[:max_chars] + "…") if len(text) > max_chars else text


class Figure(GObject.Object, figure.Figure):
    """Custom Figure."""

    __gtype_name__ = "GraphsFigure"

    def __init__(
        self,
        style_params: Graphs.StyleParameters,
        items: Gio.ListModel,
        parent=None,
        figure_settings: Graphs.FigureSettings = None,
    ):
        GObject.Object.__init__(self)
        self._style_params = style_params
        self._items = items
        self.parent = parent
        self._use_style()
        graphs_params = self._style_params.graphs_params
        self._title_font = FontProperties(graphs_params["titlefont"])
        self._label_font = FontProperties(graphs_params["labelfont"])
        self._tick_label_font = FontProperties(graphs_params["ticklabelfont"])
        self._legend_font = FontProperties(graphs_params["legendfont"])
        self.interacting = False
        figure.Figure.__init__(self, tight_layout=True)

        self.axis = self.add_subplot(111)
        self.top_left_axis = self.axis.twiny()
        self.right_axis = self.axis.twinx()
        self.top_right_axis = self.top_left_axis.twinx()
        self._apply_fonts()
        self._legend_axis = self.axis
        self._legend_hold = None
        self._legend_hold_id = None
        self._artists = []

        self._scales = ["linear"] * len(Graphs.Direction)
        self._units = [Graphs.Unit.get_default()] * len(Graphs.Direction)
        if figure_settings is not None:
            for direction in Graphs.Direction:
                name = Graphs.direction_to_string(direction)
                self._scales[direction] = Graphs.scale_to_string(
                    figure_settings.get_property(f"{name}_scale"),
                )
                self._units[direction] = \
                    figure_settings.get_property(f"{name}_unit")
                self._apply_scale(direction)

            limits = figure_settings.get_limits().values()
            self.axis.set_xlim(limits[0], limits[1])
            self.axis.set_ylim(limits[4], limits[5])
            self.top_left_axis.set_xlim(limits[2], limits[3])
            self.top_left_axis.set_ylim(limits[4], limits[5])
            self.right_axis.set_xlim(limits[0], limits[1])
            self.right_axis.set_ylim(limits[6], limits[7])
            self.top_right_axis.set_xlim(limits[2], limits[3])
            self.top_right_axis.set_ylim(limits[6], limits[7])

            self._set_title(figure_settings.get_title())
            self.axis.set_xlabel(
                figure_settings.get_bottom_label(),
                picker=True,
            ).id = "bottom_label"
            self.top_left_axis.set_xlabel(
                figure_settings.get_top_label(),
                picker=True,
            ).id = "top_label"
            self.axis.set_ylabel(
                figure_settings.get_left_label(),
                picker=True,
            ).id = "left_label"
            self.right_axis.set_ylabel(
                figure_settings.get_right_label(),
                picker=True,
            ).id = "right_label"

            self._legend = figure_settings.get_legend()
            pos = figure_settings.get_legend_position()
            legend_position = Graphs.legend_position_to_string(pos)
            self._legend_position = legend_position.replace("-", " ")
            self._legend_x = figure_settings.get_legend_x()
            self._legend_y = figure_settings.get_legend_y()
        else:
            self._legend = True
            self._legend_position = "best"
            self._legend_x = self._legend_y = -1

        self._item_handler = items.connect("items-changed", self._redraw)
        self._redraw()

    def _use_style(self) -> None:
        """Apply the style, as other figures may have changed rcParams."""
        pyplot.rcParams.update(self._style_params.style_params)

    def _apply_fonts(self) -> None:
        """Set the fonts of the title, axis labels and tick labels."""
        self.axis.title.set_fontproperties(self._title_font)
        for axis in self.axes:
            for xy_axis in (axis.xaxis, axis.yaxis):
                xy_axis.label.set_fontproperties(self._label_font)
                xy_axis.offsetText.set_fontproperties(self._tick_label_font)
                for tick in (*xy_axis.majorTicks, *xy_axis.minorTicks):
                    tick.label1.set_fontproperties(self._tick_label_font)
                    tick.label2.set_fontproperties(self._tick_label_font)

    def _set_title(self, title: str) -> None:
        """Set the title and its font."""
        self._use_style()
        self.axis.set_title(title, picker=True).id = "title"
        self.axis.title.set_fontproperties(self._title_font)

    def draw(self, renderer) -> None:
        """Draw the figure with its style."""
        self._use_style()
        figure.Figure.draw(self, renderer)

    def savefig(self, *args, **kwargs) -> None:
        """Save the figure, keeping the weight and width of variable fonts."""
        for font in (
            self._title_font,
            self._label_font,
            self._tick_label_font,
            self._legend_font,
        ):
            fonts.use_static_copy(font)
        figure.Figure.savefig(self, *args, **kwargs)

    def _drop_artists(self) -> None:
        """Release the current artist wrappers and their subscriptions."""
        for handle in self._artists:
            for binding in handle.bindings:
                binding.unbind()
            with contextlib.suppress(AttributeError):
                handle.disconnect_item()
        self._artists = []

    def detach(self) -> None:
        """Stop tracking the data model before the canvas is replaced."""
        if self._item_handler is not None:
            self._items.disconnect(self._item_handler)
            self._item_handler = None
        self._drop_artists()

    def _redraw(self, *_args) -> None:
        logging.debug("redrawing figure")
        self._use_style()
        # bottom, top, left, right
        used_axes = [False, False, False, False]
        visible_axes = [False, False, False, False]
        for item in self._items:
            if isinstance(item, Graphs.VariableItem):
                continue
            xposition = item.get_xposition()
            yposition = item.get_yposition()
            visible_axes[xposition] = True
            visible_axes[2 + yposition] = True
            used_axes[xposition + 2 * yposition] = True
        if not any(visible_axes):
            visible_axes = (True, False, True, False)  # Left and bottom
            used_axes = (True, False, False, False)  # self.axis visible
            self._legend_axis = self.axis

        params = self._style_params.style_params
        graphs_params = self._style_params.graphs_params
        draw_frame = params["axes.spines.bottom"]
        ticks = "both" if params["xtick.minor.visible"] else "major"
        for directions, axis, used \
                in zip(AXES_DIRECTIONS, self.axes, used_axes):
            axis.get_xaxis().set_visible(False)
            axis.get_yaxis().set_visible(False)
            # Set tick where requested, as long as that axis is not occupied
            # and visible
            if (
                params[f"xtick.{directions[0]}"]
                or params[f"ytick.{directions[1]}"]
            ):
                tick_params = {}
                for i in Graphs.Direction:
                    direction = Graphs.direction_to_string(i)
                    tick_shown = (
                        (draw_frame and not visible_axes[i])
                        or direction in directions
                    ) and params[f"{'x' if i < 2 else 'y'}tick.{direction}"]

                    tick_params[direction] = tick_shown
                    if graphs_params["ticklabels"]:
                        tick_params[f"label{direction}"] = tick_shown

                axis.tick_params(which=ticks, **tick_params)

            for container in list(axis.containers):
                container.remove()
            for handle in [*axis.collections, *axis.lines, *axis.texts]:
                handle.remove()
            axis_legend = axis.get_legend()
            if axis_legend is not None:
                axis_legend.remove()
            for direction in Graphs.Direction:
                direction = Graphs.direction_to_string(direction)
                axis.spines[direction].set_visible(
                    direction in directions and used or draw_frame,
                )
            if used:
                self._legend_axis = axis

        self.axis.get_xaxis().set_visible(visible_axes[0])
        self.top_left_axis.get_xaxis().set_visible(visible_axes[1])
        self.axis.get_yaxis().set_visible(visible_axes[2])
        self.right_axis.get_yaxis().set_visible(visible_axes[3])

        self._drop_artists()
        self._artists = [
            artist.new_for_item(self, item)
            for item in reversed(self._items)
            if not isinstance(item, Graphs.VariableItem)
        ]
        self.update_legend()

    def _apply_scale(self, direction: Graphs.Direction) -> None:
        self._use_style()
        target = Graphs.direction_to_string(direction)
        scale = self._scales[direction]
        affected_axes = (
            axis for directions, axis in zip(AXES_DIRECTIONS, self.axes)
            if target in directions
        )

        for axis in affected_axes:
            if Graphs.direction_is_x(direction):
                target_ax = axis.xaxis
                set_scale = axis.set_xscale
                set_lim = axis.set_xlim
            else:
                target_ax = axis.yaxis
                set_scale = axis.set_yscale
                set_lim = axis.set_ylim

            set_scale(scale)

            if isinstance(self._units[direction], Graphs.DateTimeUnit):
                locator = scales.DateLocator()
                target_ax.set_major_locator(locator)
                formatter = dates.ConciseDateFormatter(locator)
                target_ax.set_major_formatter(formatter)

            set_lim(None, None)

        self.queue_draw()

    def update_legend(self, *_args) -> None:
        """Update the legend or hide if not used."""
        if self._legend and self._artists:
            handles = [
                handle.get_artist() for handle in self._artists
                if handle.legend and handle.visible
            ]
            if handles:
                max_char = max(10, int(self.bbox.width / 15))
                labels = [_ellipsize(h.get_label(), max_char) for h in handles]
                self._use_style()
                legend = self._legend_axis.legend(
                    handles=handles,
                    labels=labels,
                    frameon=True,
                    reverse=True,
                    prop=self._legend_font,
                )
                self._place_legend(legend)
                self.queue_draw()
                return
        legend = self._legend_axis.get_legend()
        if legend is not None:
            legend.remove()
        self.queue_draw()

    def set_properties(*args):
        """Pass method on to Figure."""
        figure.Figure.set_properties(*args)

    def set_property(*args):
        """Pass method on to Figure."""
        figure.Figure.set_property(*args)

    # Overwritten function
    def get_layout_engine(self):
        """Skip the layout while the view is changing."""
        if self.interacting:
            return None
        return super().get_layout_engine()

    def begin_interaction(self) -> None:
        """Keep the layout and legend in place while the view changes."""
        if self.interacting:
            return
        self.interacting = True
        self._auto_label_position(False)
        if self._legend_hold_id is not None:
            GObject.source_remove(self._legend_hold_id)
            self._legend_hold_id = None
        else:
            self._pin_legend()

    def end_interaction(self) -> None:
        """Update the data, layout and legend for the new view."""
        if not self.interacting:
            return
        self.interacting = False
        self._auto_label_position(True)
        for handle in self._artists:
            if hasattr(handle, "flush_view_change"):
                handle.flush_view_change()
        self._release_legend()
        self.queue_draw()

    def _auto_label_position(self, auto: bool) -> None:
        """Set whether the y labels move along with the tick labels."""
        for ax in self.axes:
            ax.yaxis._autolabelpos = auto

    def hold_legend(self) -> None:
        """Keep the legend in place for as long as a variable is changing."""
        if self._legend_hold_id is not None:
            GObject.source_remove(self._legend_hold_id)
        elif not self._pin_legend():
            return
        self._legend_hold_id = \
            GObject.timeout_add(300, self._release_legend)

    def _pin_legend(self) -> bool:
        legend = self._legend_axis.get_legend()
        if legend is None:
            return False
        to_axes = self._legend_axis.transAxes.inverted()
        self._legend_hold = tuple(
            to_axes.transform(legend.get_window_extent().p0),
        )
        self._place_legend(legend)
        return True

    def _release_legend(self) -> bool:
        self._legend_hold_id = None
        self._legend_hold = None
        legend = self._legend_axis.get_legend()
        if legend is not None:
            self._place_legend(legend)
            self.queue_draw()
        return False

    def _place_legend(self, legend) -> None:
        x, y = self._legend_x, self._legend_y
        if self._legend_position == "manual" and x >= 0:
            vertical = "upper" if y > 0.5 else "lower"
            horizontal = "right" if x > 0.5 else "left"
            legend.set_loc(f"{vertical} {horizontal}")
            legend.set_bbox_to_anchor((x, y))
            legend.borderaxespad = 0
        elif self._legend_hold is not None:
            legend.set_loc(self._legend_hold)
        elif self._legend_position == "manual":
            legend.set_loc("best")
        else:
            legend.set_loc(self._legend_position)

    def get_draggable_legend(self):
        """Get the legend if it can be dragged."""
        if self._legend_position == "manual":
            return self._legend_axis.get_legend()
        return None

    def move_legend(self, x: float, y: float) -> None:
        """Move the lower left corner of the legend to x, y in pixels."""
        legend = self._legend_axis.get_legend()
        to_axes = self._legend_axis.transAxes.inverted()
        width, height = legend.get_window_extent().transformed(to_axes).size
        x, y = to_axes.transform((x, y))
        x = min(max(x, 0), 1 - width)
        y = min(max(y, 0), 1 - height)
        # Use the closest corner, so it stays at the edges when resizing
        self._legend_x = x + width if x + width / 2 > 0.5 else x
        self._legend_y = y + height if y + height / 2 > 0.5 else y
        self._place_legend(legend)
        self.queue_draw()

    def queue_draw(self) -> None:
        """Queue a draw when in a canvas."""
        with contextlib.suppress(AttributeError):
            self.canvas.queue_draw()

    @GObject.Property(type=bool, default=True)
    def legend(self) -> bool:
        """Whether or not, the legend is visible."""
        return self._legend

    @legend.setter
    def legend(self, legend: bool) -> None:
        self._legend = legend
        self.update_legend()

    @GObject.Property(
        type=Graphs.LegendPosition,
        default=Graphs.LegendPosition.BEST,
    )
    def legend_position(self) -> int:
        """Legend Position."""
        legend_position = self._legend_position.replace(" ", "-")
        return Graphs.LegendPosition.from_string(legend_position)

    @legend_position.setter
    def legend_position(self, pos: Graphs.LegendPosition) -> None:
        legend_position = Graphs.legend_position_to_string(pos)
        self._legend_position = legend_position.replace("-", " ")
        legend = self._legend_axis.get_legend()
        if legend is not None and self._legend_position == "manual" \
                and self._legend_x < 0:
            self.move_legend(*legend.get_window_extent().p0)
            self.notify("legend-x")
            self.notify("legend-y")
        self.update_legend()

    @GObject.Property(type=float, default=-1)
    def legend_x(self) -> float:
        """Horizontal position of the legend when placed manually."""
        return self._legend_x

    @legend_x.setter
    def legend_x(self, value: float) -> None:
        self._legend_x = value
        self.update_legend()

    @GObject.Property(type=float, default=-1)
    def legend_y(self) -> float:
        """Vertical position of the legend when placed manually."""
        return self._legend_y

    @legend_y.setter
    def legend_y(self, value: float) -> None:
        self._legend_y = value
        self.update_legend()

    @GObject.Property(type=str)
    def title(self) -> str:
        """Figure title."""
        return self.axis.get_title()

    @title.setter
    def title(self, title: str) -> None:
        self._set_title(title)
        self.queue_draw()

    @GObject.Property(type=str)
    def bottom_label(self) -> str:
        """Label of the bottom axis."""
        return self.axis.get_xlabel()

    @bottom_label.setter
    def bottom_label(self, label: str) -> None:
        self.axis.set_xlabel(label, picker=True).id = "bottom_label"
        self.queue_draw()

    @GObject.Property(type=str)
    def left_label(self) -> str:
        """Label of the left axis."""
        return self.axis.get_ylabel()

    @left_label.setter
    def left_label(self, label: str) -> None:
        self.axis.set_ylabel(label, picker=True).id = "left_label"
        self.queue_draw()

    @GObject.Property(type=str)
    def top_label(self) -> str:
        """Label of the top axis."""
        return self.top_left_axis.get_xlabel()

    @top_label.setter
    def top_label(self, label: str) -> None:
        self.top_left_axis.set_xlabel(label, picker=True).id = "top_label"
        self.queue_draw()

    @GObject.Property(type=str)
    def right_label(self) -> str:
        """Label of the right axis."""
        return self.right_axis.get_ylabel()

    @right_label.setter
    def right_label(self, label: str) -> None:
        self.right_axis.set_ylabel(label, picker=True).id = "right_label"
        self.queue_draw()

    @GObject.Property(type=int)
    def bottom_scale(self) -> int:
        """Scale of the bottom axis."""
        return Graphs.scale_from_string(self.axis.get_xscale())

    @bottom_scale.setter
    def bottom_scale(self, scale: int) -> None:
        self._scales[Graphs.Direction.BOTTOM] = Graphs.scale_to_string(scale)
        self._apply_scale(Graphs.Direction.BOTTOM)

    @GObject.Property(type=int)
    def left_scale(self) -> int:
        """Scale of the left axis."""
        return Graphs.scale_from_string(self.axis.get_yscale())

    @left_scale.setter
    def left_scale(self, scale: int) -> None:
        self._scales[Graphs.Direction.LEFT] = Graphs.scale_to_string(scale)
        self._apply_scale(Graphs.Direction.LEFT)

    @GObject.Property(type=int)
    def top_scale(self) -> int:
        """Scale of the top axis."""
        return Graphs.scale_from_string(self.top_left_axis.get_xscale())

    @top_scale.setter
    def top_scale(self, scale: int) -> None:
        self._scales[Graphs.Direction.TOP] = Graphs.scale_to_string(scale)
        self._apply_scale(Graphs.Direction.TOP)

    @GObject.Property(type=int)
    def right_scale(self) -> int:
        """Scale of the right axis."""
        return Graphs.scale_from_string(self.right_axis.get_yscale())

    @right_scale.setter
    def right_scale(self, scale: int) -> None:
        self._scales[Graphs.Direction.RIGHT] = Graphs.scale_to_string(scale)
        self._apply_scale(Graphs.Direction.RIGHT)

    @GObject.Property(type=Graphs.Unit)
    def bottom_unit(self) -> Graphs.Unit:
        """Units of the bottom axis."""
        return self._units[Graphs.Direction.BOTTOM]

    @bottom_unit.setter
    def bottom_unit(self, unit: Graphs.Unit) -> None:
        self._units[Graphs.Direction.BOTTOM] = unit
        self._apply_scale(Graphs.Direction.BOTTOM)

    @GObject.Property(type=Graphs.Unit)
    def left_unit(self) -> Graphs.Unit:
        """Units of the left axis."""
        return self._units[Graphs.Direction.LEFT]

    @left_unit.setter
    def left_unit(self, unit: Graphs.Unit) -> None:
        self._units[Graphs.Direction.LEFT] = unit
        self._apply_scale(Graphs.Direction.LEFT)

    @GObject.Property(type=Graphs.Unit)
    def top_unit(self) -> Graphs.Unit:
        """Units of the top axis."""
        return self._units[Graphs.Direction.TOP]

    @top_unit.setter
    def top_unit(self, unit: Graphs.Unit) -> None:
        self._units[Graphs.Direction.TOP] = unit
        self._apply_scale(Graphs.Direction.TOP)

    @GObject.Property(type=Graphs.Unit)
    def right_unit(self) -> Graphs.Unit:
        """Units of the right axis."""
        return self._units[Graphs.Direction.RIGHT]

    @right_unit.setter
    def right_unit(self, unit: Graphs.Unit) -> None:
        self._units[Graphs.Direction.RIGHT] = unit
        self._apply_scale(Graphs.Direction.RIGHT)

    @GObject.Property(type=float)
    def min_bottom(self) -> float:
        """Lower limit for the bottom axis."""
        return self.axis.get_xlim()[0]

    @min_bottom.setter
    def min_bottom(self, value: float) -> None:
        for axis in (self.axis, self.right_axis):
            axis.set_xlim(value, None)
        self.queue_draw()

    @GObject.Property(type=float)
    def max_bottom(self) -> float:
        """Upper limit for the bottom axis."""
        return self.axis.get_xlim()[1]

    @max_bottom.setter
    def max_bottom(self, value: float) -> None:
        for axis in (self.axis, self.right_axis):
            axis.set_xlim(None, value)
        self.queue_draw()

    @GObject.Property(type=float)
    def min_left(self) -> float:
        """Lower limit for the left axis."""
        return self.axis.get_ylim()[0]

    @min_left.setter
    def min_left(self, value: float) -> None:
        for axis in (self.axis, self.top_left_axis):
            axis.set_ylim(value, None)
        self.queue_draw()

    @GObject.Property(type=float)
    def max_left(self) -> float:
        """Upper limit for the left axis."""
        return self.axis.get_ylim()[1]

    @max_left.setter
    def max_left(self, value: float) -> None:
        for axis in (self.axis, self.top_left_axis):
            axis.set_ylim(None, value)
        self.queue_draw()

    @GObject.Property(type=float)
    def min_top(self) -> float:
        """Lower limit for the top axis."""
        return self.top_left_axis.get_xlim()[0]

    @min_top.setter
    def min_top(self, value: float) -> None:
        for axis in (self.top_left_axis, self.top_right_axis):
            axis.set_xlim(value, None)
        self.queue_draw()

    @GObject.Property(type=float)
    def max_top(self) -> float:
        """Upper limit for the top axis."""
        return self.top_left_axis.get_xlim()[1]

    @max_top.setter
    def max_top(self, value: float) -> None:
        for axis in (self.top_left_axis, self.top_right_axis):
            axis.set_xlim(None, value)
        self.queue_draw()

    @GObject.Property(type=float)
    def min_right(self) -> float:
        """Lower limit for the right axis."""
        return self.right_axis.get_ylim()[0]

    @min_right.setter
    def min_right(self, value: float) -> None:
        for axis in (self.right_axis, self.top_right_axis):
            axis.set_ylim(value, None)
        self.queue_draw()

    @GObject.Property(type=float)
    def max_right(self) -> float:
        """Upper limit for the right axis."""
        return self.right_axis.get_ylim()[1]

    @max_right.setter
    def max_right(self, value: float) -> None:
        for axis in (self.right_axis, self.top_right_axis):
            axis.set_ylim(None, value)
        self.queue_draw()
