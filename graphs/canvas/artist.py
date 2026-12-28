# SPDX-License-Identifier: GPL-3.0-or-later
"""
Wrapper classes for mpl artists.

Provides GObject based wrappers for mpl artists.
"""
import math
import time
from itertools import islice

from gi.repository import GObject, Graphs

from graphs import utilities
from graphs.math import ast

from matplotlib import artist, pyplot
from matplotlib.cbook import STEP_LOOKUP_MAP, contiguous_regions
from matplotlib.figure import Figure

import numpy

from scipy.stats import median_abs_deviation

import sympy
from sympy.abc import x
from sympy.calculus.singularities import singularities as find_singularities


def _find_row_extrema(rows):
    """Find the position of the min and max within each row, ignoring NaN."""
    blanked = numpy.isnan(rows)
    return (
        numpy.where(blanked, numpy.inf, rows).argmin(axis=1),
        numpy.where(blanked, -numpy.inf, rows).argmax(axis=1),
    )


def _decimate(x_keys, ydata, nan_indices, sorted_x, x_start, x_stop, pixels):
    """Return the indices that will be drawn."""
    point_count = len(ydata)
    if point_count < Graphs.DOWNSAMPLE_THRESHOLD:
        return None

    first, last = 0, point_count
    if sorted_x:
        view_low, view_high = min(x_start, x_stop), max(x_start, x_stop)
        first = max(0, int(numpy.searchsorted(x_keys, view_low, "left")) - 1)
        last = min(
            point_count,
            int(numpy.searchsorted(x_keys, view_high, "right")) + 1,
        )

    bucket_count = max(128, int(pixels))
    visible_count = last - first
    if visible_count <= bucket_count * 2:
        if visible_count == point_count:
            return None
        return numpy.arange(first, last)

    bucket_size = math.ceil(visible_count / bucket_count)
    bucket_count = visible_count // bucket_size
    bucketed_end = first + bucket_size * bucket_count
    buckets = ydata[first:bucketed_end].reshape(bucket_count, bucket_size)
    bucket_starts = first + numpy.arange(bucket_count) * bucket_size
    lowest = buckets.argmin(axis=1) + bucket_starts
    highest = buckets.argmax(axis=1) + bucket_starts
    selected = [lowest, highest, numpy.array((first, last - 1))]

    gaps = nan_indices[(nan_indices >= first) & (nan_indices < last)]
    if gaps.size:
        selected += _fix_nan_extrema(
            gaps,
            buckets,
            bucket_starts,
            bucket_size,
            first,
            bucketed_end,
            lowest,
            highest,
        )

    if bucketed_end < last:  # remainder that did not fill a whole bucket
        remainder = ydata[bucketed_end:last].reshape(1, -1)
        selected.append(
            bucketed_end + numpy.concatenate(_find_row_extrema(remainder)),
        )
    return numpy.unique(numpy.concatenate(selected))


def _fix_nan_extrema(
    gaps,
    buckets,
    bucket_starts,
    bucket_size,
    first,
    bucketed_end,
    lowest,
    highest,
):
    """Pick better extrema for the buckets that contain a NaN."""
    bucketed_gaps = gaps[gaps < bucketed_end]
    gap_buckets, first_of_bucket = numpy.unique(
        (bucketed_gaps - first) // bucket_size,
        return_index=True,
    )
    low_within, high_within = _find_row_extrema(buckets[gap_buckets])
    lowest[gap_buckets] = bucket_starts[gap_buckets] + low_within
    highest[gap_buckets] = bucket_starts[gap_buckets] + high_within

    breaks = [bucketed_gaps[first_of_bucket]]
    trailing_gaps = gaps[gaps >= bucketed_end]
    if trailing_gaps.size:
        breaks.append(trailing_gaps[:1])
    return breaks


def _to_stems(xdata, ydata):
    """Return lines from zero to each point, separated by NaN."""
    zeros = numpy.zeros_like(ydata)
    gaps = numpy.full_like(ydata, numpy.nan)
    return (
        numpy.column_stack((xdata, xdata, gaps)).ravel(),
        numpy.column_stack((zeros, ydata, gaps)).ravel(),
    )


def _bar_edges(positions, width, before, skipped):
    """Return the left and right edges of the bars around each position."""
    left = positions - before * width
    right = left + width
    finite = numpy.flatnonzero(numpy.isfinite(positions))
    if skipped and finite.size:
        order = finite[numpy.argsort(positions[finite])]
        ordered = positions[order]
        gaps = numpy.diff(
            ordered,
            prepend=ordered[0] - width,
            append=ordered[-1] + width,
        )
        left[order] = ordered - before * gaps[:-1]
        right[order] = ordered + (1 - before) * gaps[1:]
    return left, right


def new_for_item(fig: Figure, item: Graphs.Item) -> GObject.Object:
    """
    Create a new artist for an item.

    Creates bindings between item and artist properties so changes are handled
    automatically.
    """
    if isinstance(item, Graphs.DataItem):
        cls = DataItemArtistWrapper
    elif isinstance(item, Graphs.EquationItem):
        cls = EquationItemArtistWrapper
    elif isinstance(item, Graphs.TextItem):
        cls = TextItemArtistWrapper
    elif isinstance(item, Graphs.FillItem):
        cls = FillItemArtistWrapper
    elif isinstance(item, Graphs.MarkerItem):
        cls = MarkerItemArtistWrapper
    artist_wrapper = cls(
        fig.axes[item.get_yposition() * 2 + item.get_xposition()],
        item,
    )
    artist_wrapper.bindings = [
        item.bind_property(prop, artist_wrapper, prop, 0)
        for prop in dir(artist_wrapper.props)
        if not (prop == "label" and artist_wrapper.legend)
    ]
    artist_wrapper.props.visible = item.get_visible()
    artist_wrapper.connect("notify", lambda _x, _y: fig.update_legend())
    return artist_wrapper


class ItemArtistWrapper(GObject.Object):
    """Wrapper for base Item."""

    __gtype_name__ = "GraphsItemArtistWrapper"
    legend = False
    _covered = None

    def _left_drawn_range(self) -> bool:
        """Whether a gesture moved the view past the drawn data."""
        if not self._axis.figure.interacting or self._covered is None:
            return False
        low, high = sorted(self._covered)
        view = self._axis.get_xlim()
        return min(view) < low or max(view) > high

    def _wait_for_gesture(self) -> bool:
        """Whether to update the data only once the gesture ends."""
        return self._axis.figure.interacting and not self._left_drawn_range()

    def get_artist(self) -> artist:
        """Get underlying mpl artist."""
        return self._artist

    @GObject.Property(type=str, default="")
    def name(self) -> str:
        """Get name/label property."""
        return self._artist.get_label()

    @name.setter
    def name(self, name: str) -> None:
        """Set name/label property."""
        self._artist.set_label(name)

    @GObject.Property(type=str, default="000000")
    def color(self) -> str:
        """Get color property."""
        return self._color_artist.get_color()

    @color.setter
    def color(self, color: str) -> None:
        """Set color property."""
        self._color_artist.set_color(color)

    @GObject.Property(type=float, default=1)
    def alpha(self) -> float:
        """Get alpha property."""
        return self._color_artist.get_alpha()

    @alpha.setter
    def alpha(self, alpha: float) -> None:
        """Set alpha property."""
        self._artist.set_alpha(alpha)

    @GObject.Property(type=bool, default=True)
    def visible(self) -> bool:
        """Get visible property."""
        return self._artist.get_visible()

    @visible.setter
    def visible(self, visible: bool) -> None:
        """Set visible property."""
        self._artist.set_visible(visible)


class DataItemArtistWrapper(ItemArtistWrapper):
    """Wrapper for DataItem."""

    __gtype_name__ = "GraphsDataItemArtistWrapper"
    selected = GObject.Property(type=bool, default=True)
    linewidth = GObject.Property(type=float, default=3)
    markersize = GObject.Property(type=float, default=7)
    barwidth = GObject.Property(type=float, default=0.8)
    baralign = GObject.Property(type=int, default=Graphs.DataBarAlign.CENTER)
    edgecolor = GObject.Property(type=str, default="#000000")
    edgewidth = GObject.Property(type=float, default=0)
    stepposition = GObject.Property(
        type=int,
        default=Graphs.DataStepPosition.MID,
    )
    legend = GObject.Property(type=bool, default=True)
    downsample = GObject.Property(type=bool, default=True)

    @GObject.Property(type=Graphs.DataHolder)
    def data(self) -> Graphs.DataHolder:
        """Get data property."""
        raise NotImplementedError

    @data.setter
    def data(self, data: Graphs.DataHolder) -> None:
        """Set data property."""
        self._store(data)
        self._apply_lod()

    def _store(self, data: Graphs.DataHolder) -> None:
        """Cache the full resolution data."""
        if self._generated:
            self._full = self._handle_singularities(data)
        else:
            self._full = tuple(
                utilities.vector_to_ndarray(v) for v in (
                    data.get_xdata(), data.get_ydata(),
                    data.get_xerr(), data.get_yerr(),
                )
            )
        xdata = self._full[0]
        step = numpy.diff(xdata)
        self._sorted = bool(numpy.all(step[~numpy.isnan(step)] >= 0))
        self._keys = numpy.maximum.accumulate(
            numpy.nan_to_num(xdata, nan=-numpy.inf),
        ) if numpy.isnan(xdata).any() else xdata
        self._nans = numpy.flatnonzero(numpy.isnan(self._full[1]))

    def _queue_lod(self, *_args) -> None:
        """Debounce level of detail updates while panning or resizing."""
        if self._lod_timeout_id is not None:
            GObject.source_remove(self._lod_timeout_id)
        self._lod_timeout_id = GObject.timeout_add(
            100,
            self._lod_timeout_callback,
        )
        if self._left_drawn_range():
            self.flush_view_change()

    def flush_view_change(self) -> None:
        """Apply a pending level of detail update now."""
        if self._lod_timeout_id is not None:
            GObject.source_remove(self._lod_timeout_id)
            self._lod_timeout_callback()

    def _lod_timeout_callback(self) -> bool:
        if self._wait_for_gesture():
            return True
        self._lod_timeout_id = None
        self._apply_lod()
        if self._axis.figure.parent is not None:
            self._axis.figure.parent.queue_draw()
        return False

    def _apply_lod(self, *_args) -> None:
        """Draw at a level of detail matching the current view."""
        xdata, ydata, xerr, yerr = self._full
        decimate = self.props.downsample \
            and self._axis.figure.parent is not None
        if decimate:
            x_start, x_stop = self._axis.get_xlim()
            scale = Graphs.scale_from_string(self._axis.get_xscale())
            lower = Graphs.get_value_at_fraction(-1, x_start, x_stop, scale)
            upper = Graphs.get_value_at_fraction(2, x_start, x_stop, scale)
            indices = _decimate(
                self._keys,
                ydata,
                self._nans,
                self._sorted,
                lower,
                upper,
                self._axis.bbox.width * 3,
            )
        else:
            indices = None
        self._covered = None if indices is None else (lower, upper)
        if indices is not None:
            xdata, ydata = xdata[indices], ydata[indices]
            xerr = None if xerr is None else xerr[indices]
            yerr = None if yerr is None else yerr[indices]
        if self._plottype == Graphs.DataPlotType.BARS:
            skipped = indices is not None \
                and numpy.any(numpy.diff(indices) > 1)
            left, right, xdata = self._to_bars(xdata, skipped)
            self._draw_bars(left, right - left, ydata)
        elif self._plottype == Graphs.DataPlotType.STEMS:
            self._data.set_data(*_to_stems(xdata, ydata))
        else:
            self._data.set_data((xdata, ydata))

        if xerr is not None:
            start = numpy.column_stack((xdata - xerr, ydata))
            end = numpy.column_stack((xdata + xerr, ydata))
            self._xbar.set_segments(numpy.stack((start, end), axis=1))
            self._xcaps[0].set_data(xdata - xerr, ydata)
            self._xcaps[1].set_data(xdata + xerr, ydata)

        if yerr is not None:
            start = numpy.column_stack((xdata, ydata - yerr))
            end = numpy.column_stack((xdata, ydata + yerr))
            self._ybar.set_segments(numpy.stack((start, end), axis=1))
            self._ycaps[0].set_data(xdata, ydata - yerr)
            self._ycaps[1].set_data(xdata, ydata + yerr)

    def _to_bars(self, xdata, skipped) -> tuple:
        """Return the left and right edges and the centers of the bars."""
        transform = self._axis.xaxis.get_transform()
        steps = numpy.diff(numpy.sort(transform.transform(self._full[0])))
        steps = steps[steps > 0]
        if not steps.size:
            missing = numpy.full_like(xdata, numpy.nan)
            return missing, missing, xdata

        start, stop = transform.transform(self._axis.get_xlim())
        pixel = abs(stop - start) / max(self._axis.bbox.width, 1)
        width = max(self.props.barwidth * steps.min(), pixel)
        before = 0.5
        if self.props.baralign == Graphs.DataBarAlign.LEFT_EDGE:
            before = 0
        elif self.props.baralign == Graphs.DataBarAlign.RIGHT_EDGE:
            before = 1
        left, right = _bar_edges(
            transform.transform(xdata),
            width,
            before,
            skipped,
        )
        inverse = transform.inverted()
        return (
            inverse.transform(left),
            inverse.transform(right),
            inverse.transform((left + right) / 2),
        )

    def _draw_bars(self, left, widths, heights) -> None:
        """Replace the bars, a BarContainer can't be updated in place."""
        self._barcontainer.remove()
        self._barcontainer = self._axis.bar(
            left,
            heights,
            widths,
            align="edge",
            color=self._data.get_color(),
            edgecolor=self.props.edgecolor,
            linewidth=self.props.edgewidth,
            alpha=self._data.get_alpha(),
            label=self._artist.get_label(),
            visible=self._visible,
        )

    def _apply_visibility(self) -> None:
        """Apply the combined visibility flags to line, bars and caps."""
        bars = self._plottype == Graphs.DataPlotType.BARS
        self._data.set_visible(self._visible and not bars)
        for patch in self._barcontainer:
            patch.set_visible(self._visible and bars)
        for bar, caps, show in (
            (self._xbar, self._xcaps, self._showxerr),
            (self._ybar, self._ycaps, self._showyerr),
        ):
            if bar is None:
                continue
            visible = self._visible and show
            bar.set_visible(visible)
            for cap in caps:
                cap.set_visible(visible)

    @GObject.Property(type=bool, default=True)
    def showxerr(self) -> bool:
        """Get showxerr property."""
        raise NotImplementedError

    @showxerr.setter
    def showxerr(self, showxerr: bool) -> None:
        """Set showxerr property."""
        self._showxerr = showxerr
        self._apply_visibility()

    @GObject.Property(type=bool, default=True)
    def showyerr(self) -> bool:
        """Get showyerr property."""
        raise NotImplementedError

    @showyerr.setter
    def showyerr(self, showyerr: bool) -> None:
        """Set showyerr property."""
        self._showyerr = showyerr
        self._apply_visibility()

    @GObject.Property(type=int, default=Graphs.DataLinestyle.SOLID)
    def linestyle(self) -> Graphs.DataLinestyle:
        """Get linestyle property."""
        return Graphs.data_linestyle_from_style(self._data.get_linestyle())

    @linestyle.setter
    def linestyle(self, linestyle: Graphs.DataLinestyle) -> None:
        """Set linestyle property."""
        linestyle = Graphs.python_data_linestyle_to_style(linestyle)
        self._data.set_linestyle(linestyle)

    @GObject.Property(type=int, default=Graphs.DataMarkerstyle.NONE)
    def markerstyle(self) -> Graphs.DataMarkerstyle:
        """Get markerstyle property."""
        return Graphs.data_markerstyle_from_style(self._data.get_marker())

    @markerstyle.setter
    def markerstyle(self, markerstyle: Graphs.DataMarkerstyle) -> None:
        """Set markerstyle property."""
        markerstyle = Graphs.python_data_markerstyle_to_style(markerstyle)
        self._data.set_marker(markerstyle)

    @GObject.Property(type=int, default=Graphs.DataPlotType.LINE)
    def plottype(self) -> Graphs.DataPlotType:
        """Get plottype property."""
        return self._plottype

    @plottype.setter
    def plottype(self, plottype: Graphs.DataPlotType) -> None:
        """Set plottype property."""
        self._plottype = plottype
        self._apply_drawstyle()
        self._apply_lod()
        self._apply_visibility()

    def _apply_drawstyle(self, *_args) -> None:
        """Draw stairs as steps and only mark the tips of stems."""
        stems = self._plottype == Graphs.DataPlotType.STEMS
        self._data.set_markevery(slice(1, None, 3) if stems else None)
        if self._plottype == Graphs.DataPlotType.STAIRS:
            position = Graphs.DataStepPosition(self.props.stepposition)
            self._data.set_drawstyle("steps-" + position.value_nick)
        else:
            self._data.set_drawstyle("default")

    @GObject.Property(type=float, default=0)
    def errcapsize(self) -> float:
        """Get errcapsize property."""
        raise NotImplementedError

    @errcapsize.setter
    def errcapsize(self, errcapsize: float) -> None:
        """Set errcapsize property."""
        for cap in self._caps:
            cap.set_markersize(errcapsize * 2)

    @GObject.Property(type=float, default=1)
    def errcapthick(self) -> float:
        """Get errcapthick property."""
        raise NotImplementedError

    @errcapthick.setter
    def errcapthick(self, errcapthick: float) -> None:
        """Set errcapthick property."""
        for cap in self._caps:
            cap.set_markeredgewidth(errcapthick)

    @GObject.Property(type=float, default=1)
    def errlinewidth(self) -> float:
        """Get errlinewidth property."""
        raise NotImplementedError

    @errlinewidth.setter
    def errlinewidth(self, errlinewidth: float) -> None:
        """Set errlinewidth property."""
        for bar in self._bars:
            bar.set_linewidth(errlinewidth)

    @GObject.Property(type=bool, default=False)
    def errbarsabove(self) -> bool:
        """Get errbarsabove property."""
        raise NotImplementedError

    @errbarsabove.setter
    def errbarsabove(self, errbarsabove: bool) -> None:
        """Set errbarsabove property."""
        zorder = self._data.get_zorder()
        offset = 1 if errbarsabove else -1
        for bar in self._bars:
            bar.set_zorder(zorder + offset)

    @GObject.Property(type=str, default="")
    def errcolor(self) -> str:
        """Get errcolor property."""
        raise NotImplementedError

    @errcolor.setter
    def errcolor(self, errcolor: str) -> None:
        """Set errcolor property."""
        if not errcolor:
            return

        for bar in self._bars:
            bar.set_color(errcolor)
        for cap in self._caps:
            cap.set_color(errcolor)
            cap.set_markerfacecolor(errcolor)
            cap.set_markeredgecolor(errcolor)

    def get_artist(self) -> artist:
        """Get underlying mpl artist."""
        if self._plottype == Graphs.DataPlotType.BARS:
            return self._barcontainer
        return self._artist

    @GObject.Property(type=str, default="")
    def name(self) -> str:
        """Get name/label property."""
        return self._artist.get_label()

    @name.setter
    def name(self, name: str) -> None:
        """Set name/label property."""
        self._artist.set_label(name)
        self._barcontainer.set_label(name)

    @GObject.Property(type=str, default="000000")
    def color(self) -> str:
        """Get color property."""
        return self._data.get_color()

    @color.setter
    def color(self, color: str) -> None:
        """Set color property."""
        self._data.set_color(color)
        for patch in self._barcontainer:
            patch.set_facecolor(color)

    @GObject.Property(type=float, default=1)
    def alpha(self) -> float:
        """Get alpha property."""
        return self._data.get_alpha()

    @alpha.setter
    def alpha(self, alpha: float) -> None:
        """Set alpha property of the line, error bars and caps."""
        self._data.set_alpha(alpha)
        for part in (*self._barcontainer, *self._bars, *self._caps):
            part.set_alpha(alpha)

    @GObject.Property(type=bool, default=True)
    def visible(self) -> bool:
        """Get visible property."""
        return self._visible

    @visible.setter
    def visible(self, visible: bool) -> None:
        """Set visible property."""
        self._visible = visible
        self._apply_visibility()

    def _set_properties(self, *_args) -> None:
        linewidth, markersize = self.props.linewidth, self.props.markersize
        if not self.props.selected:
            linewidth *= 0.35
            markersize *= 0.35
        self._data.set_linewidth(linewidth)
        self._data.set_markersize(markersize)

    @staticmethod
    def _handle_singularities(data: Graphs.DataHolder) -> tuple:
        """Adjust data to handle singularity jumps."""
        xdata = utilities.vector_to_ndarray(data.get_xdata())
        ydata = utilities.vector_to_ndarray(data.get_ydata())
        xerr = utilities.vector_to_ndarray(data.get_xerr())
        yerr = utilities.vector_to_ndarray(data.get_yerr())

        if len(xdata) < 2:
            return xdata, ydata, xerr, yerr

        # Detect singularities using Median Absolute Deviation
        grad = numpy.abs(numpy.gradient(ydata, xdata))
        median = numpy.median(grad)
        mad = median_abs_deviation(grad, scale="normal")

        if mad == 0:
            mad = (xdata[1] - xdata[0]) * 0.01

        threshold = median + 6 * mad
        sign_change = numpy.sign(ydata[:-1]) != numpy.sign(ydata[1:])
        mask = (grad[:-1] > threshold) & sign_change

        if not numpy.any(mask):
            return xdata, ydata, xerr, yerr

        edges = numpy.diff(mask.astype(int))
        starts = numpy.where(edges == 1)[0] + 1
        ends = numpy.where(edges == -1)[0] + 1

        if mask[0]:
            starts = numpy.r_[0, starts]
        if mask[-1]:
            ends = numpy.r_[ends, len(mask)]

        mask = numpy.zeros_like(mask, dtype=bool)
        mask[(starts + ends) // 2] = True

        bad_points = numpy.zeros(len(xdata), dtype=bool)
        left = numpy.abs(ydata[:-1]) > numpy.abs(ydata[1:])
        bad_points[:-1] |= mask & left
        bad_points[1:] |= mask & ~left

        xdata = xdata.copy()
        ydata = ydata.copy()
        xdata[bad_points] = numpy.nan
        ydata[bad_points] = numpy.nan

        if xerr is not None:
            xerr = xerr.copy()
            xerr[bad_points] = numpy.nan

        if yerr is not None:
            yerr = yerr.copy()
            yerr[bad_points] = numpy.nan

        return xdata, ydata, xerr, yerr

    def __init__(self, axis: pyplot.axis, item: Graphs.Item) -> None:
        super().__init__()
        self._axis = axis
        self._lod_timeout_id = None
        self._generated = isinstance(item, Graphs.GeneratedDataItem)
        self.props.downsample = item.get_downsample()
        self.props.stepposition = item.get_stepposition()
        self._store(item.props.data)
        xdata, ydata, xerr, yerr = self._full
        self._artist = axis.errorbar(
            xdata,
            ydata,
            xerr=xerr,
            yerr=yerr,
            label=item.get_name(),
            color=item.get_color(),
            alpha=item.get_alpha(),
            linestyle=Graphs.python_data_linestyle_to_style(
                item.get_linestyle(),
            ),
            marker=Graphs.python_data_markerstyle_to_style(
                item.get_markerstyle(),
            ),
            capsize=item.get_errcapsize() or 1,
            capthick=item.get_errcapthick(),
            elinewidth=item.get_errlinewidth(),
            barsabove=item.get_errbarsabove(),
            ecolor=item.get_errcolor(),
        )

        self._data, self._caps, self._bars = self._artist
        self._barcontainer = axis.bar([], [])
        self._plottype = item.get_plottype()
        self._apply_drawstyle()

        # Hide caps using marker size if their cap size was 0.
        if item.get_errcapsize() == 0:
            for cap in self._caps:
                cap.set_markersize(0)

        # We iterate over bar and caps in assignments to handle all
        # combinations with error bars on either or both axes.
        bar_iter = iter(self._bars)
        cap_iter = iter(self._caps)
        self._xbar, self._xcaps = None, ()
        self._ybar, self._ycaps = None, ()

        if xerr is not None:
            self._xbar = next(bar_iter)
            self._xcaps = tuple(islice(cap_iter, 2))
        if yerr is not None:
            self._ybar = next(bar_iter)
            self._ycaps = tuple(islice(cap_iter, 2))

        self._visible = item.get_visible()
        self._showxerr = item.get_showxerr()
        self._showyerr = item.get_showyerr()
        self._apply_visibility()

        self.props.legend = item.get_legend()
        for prop in ("linewidth", "markersize", "selected"):
            self.set_property(prop, item.get_property(prop))
            self.connect(f"notify::{prop}", self._set_properties)
        self._set_properties()
        for prop in ("barwidth", "baralign", "edgecolor", "edgewidth"):
            self.set_property(prop, item.get_property(prop))
            self.connect(f"notify::{prop}", self._apply_lod)
        self._apply_lod()

        self.connect("notify::downsample", self._apply_lod)
        self.connect("notify::stepposition", self._apply_drawstyle)
        self._view_handler = \
            axis.callbacks.connect("xlim_changed", self._queue_lod)
        self._parent = axis.figure.parent
        self._resize_handler = None if self._parent is None else \
            self._parent.connect("resize", self._queue_lod)

    def disconnect_item(self) -> None:
        """Release the view and resize handlers on detach."""
        if self._lod_timeout_id is not None:
            GObject.source_remove(self._lod_timeout_id)
            self._lod_timeout_id = None
        if self._view_handler is not None:
            self._axis.callbacks.disconnect(self._view_handler)
            self._view_handler = None
        if self._resize_handler is not None:
            self._parent.disconnect(self._resize_handler)
            self._resize_handler = None


class EquationItemArtistWrapper(ItemArtistWrapper):
    """Wrapper for EquationItem."""

    __gtype_name__ = "GraphsEquationItemArtistWrapper"
    selected = GObject.Property(type=bool, default=True)
    linewidth = GObject.Property(type=float, default=3)
    legend = GObject.Property(type=bool, default=True)
    _singularities_cache = {}
    _singularities_time = 0
    _SINGULARITIES_BUDGET = 0.015

    def __init__(self, axis: pyplot.axis, item: Graphs.Item):
        super().__init__()

        self._expr = ast.sympify_item(item)
        self._axis = axis
        self._view_change_timeout_id = None
        self._variable_timeout_id = None
        self._view_handler = \
            axis.callbacks.connect("xlim_changed", self._on_view_change)
        self._artist = axis.plot(
            [],
            [],
            label=item.get_name(),
            color=item.get_color(),
            alpha=item.get_alpha(),
            linestyle=Graphs.python_equation_linestyle_to_style(
                item.get_linestyle(),
            ),
            marker="none",
        )[0]
        self._color_artist = self._artist
        self.props.legend = item.get_legend()
        for prop in ("linewidth", "selected"):
            self.set_property(prop, item.get_property(prop))
            self.connect(f"notify::{prop}", self._set_properties)

        self._equation_handler = \
            item.connect("notify::equation", self._on_equation_change)
        self._variable_handler = \
            item.connect("variable-changed", self._on_variable_change)
        self._item = item

        self._set_properties(None, None)
        self._generate_data()

    def disconnect_item(self) -> None:
        """Release the view and item subscriptions on detach."""
        if self._view_change_timeout_id is not None:
            GObject.source_remove(self._view_change_timeout_id)
            self._view_change_timeout_id = None
        if self._variable_timeout_id is not None:
            GObject.source_remove(self._variable_timeout_id)
            self._variable_timeout_id = None
        self._axis.callbacks.disconnect(self._view_handler)
        self._item.disconnect(self._equation_handler)
        self._item.disconnect(self._variable_handler)

    def flush_view_change(self) -> None:
        """Generate pending data now."""
        if self._view_change_timeout_id is not None:
            GObject.source_remove(self._view_change_timeout_id)
            self._timeout_callback()

    def _timeout_callback(self) -> bool:
        if self._wait_for_gesture():
            return True
        self._view_change_timeout_id = None
        self._generate_data()
        return False

    def _on_view_change(self, *_args) -> None:
        """Debounced view change handler that generates data after delay."""
        if self._view_change_timeout_id is not None:
            GObject.source_remove(self._view_change_timeout_id)
        self._view_change_timeout_id = \
            GObject.timeout_add(100, self._timeout_callback)
        if self._left_drawn_range():
            self.flush_view_change()

    # We cannot have a Property of type Graphs.Ast
    def _on_equation_change(self, item, _pspec) -> None:
        self._singularities_cache = False
        self._expr = ast.sympify_item(item)
        self._generate_data()

    def _on_variable_change(self, _item) -> None:
        """
        Follow a variable of the equation.

        Finding the singularities is too expensive for some equations, so
        finding singularities is timed and skipped during variable change
        when it takes too long to avoid poor performance.
        """
        if self._axis.figure.parent is None:
            self._variable_timeout_callback()
            return
        self._axis.figure.hold_legend()
        if self._singularities_time <= self._SINGULARITIES_BUDGET:
            if self._variable_timeout_id is not None:
                GObject.source_remove(self._variable_timeout_id)
            self._variable_timeout_callback()
            return
        self._generate_data(exact=False)
        if self._variable_timeout_id is not None:
            GObject.source_remove(self._variable_timeout_id)
        self._variable_timeout_id = \
            GObject.timeout_add(150, self._variable_timeout_callback)

    def _variable_timeout_callback(self) -> bool:
        self._variable_timeout_id = None
        self._singularities_cache = False
        self._expr = ast.sympify_item(self._item)
        self._generate_data()
        return False

    @GObject.Property(type=int, default=Graphs.EquationLinestyle.SOLID)
    def linestyle(self) -> Graphs.EquationLinestyle:
        """Get linestyle property."""
        linestyle = self._artist.get_linestyle()
        return Graphs.equation_linestyle.from_style(linestyle)

    @linestyle.setter
    def linestyle(self, linestyle: Graphs.EquationLinestyle) -> None:
        """Set linestyle property."""
        linestyle = Graphs.python_equation_linestyle_to_style(linestyle)
        self._artist.set_linestyle(linestyle)

    def _set_properties(self, _x, _y) -> None:
        linewidth = self.props.linewidth
        if not self.props.selected:
            linewidth *= 0.35
        self._artist.set_linewidth(linewidth)

    def _generate_data(self, exact: bool = True):
        """Generate new data for the artist."""
        x_start, x_stop = self._axis.get_xlim()
        scale = Graphs.scale_from_string(self._axis.get_xscale())

        lower = Graphs.get_value_at_fraction(-1, x_start, x_stop, scale)
        upper = Graphs.get_value_at_fraction(2, x_start, x_stop, scale)

        holder = Graphs.math_tools_program_to_data(
            self._item.get_program(),
            lower,
            upper,
            5000,
            scale,
        )
        data = utilities.get_xydata(holder)
        self._covered = (lower, upper)
        if exact:
            singularities = self._find_singularities(lower, upper)
            if singularities:
                data = self._insert_singularity_points(data, singularities)

        self._artist.set_data(*data)
        if self._axis.figure.parent is not None:
            self._axis.figure.parent.queue_draw()

    def _find_singularities(self, lower, upper):
        cached = self._singularities_cache
        if cached:
            cached_min, cached_max = cached["limits"]

            if lower >= cached_min and upper <= cached_max:
                return {
                    s
                    for s in cached["singularities"] if lower <= s <= upper
                }

            x_min, x_max = min(lower, cached_min), max(upper, cached_max)
        else:
            x_min, x_max = lower, upper

        domain = sympy.Interval(x_min, x_max)
        start = time.perf_counter()
        all_singularities = find_singularities(self._expr, x, domain)
        self._singularities_time = time.perf_counter() - start

        self._singularities_cache = {
            "limits": (x_min, x_max),
            "singularities": all_singularities,
        }

        return {s for s in all_singularities if lower <= s <= upper}

    def _insert_singularity_points(self, data, singularities) -> tuple:
        """Insert NaN and infinite value points at singularities."""
        xdata, ydata = data
        singularities_arr = numpy.fromiter(sorted(singularities), dtype=float)
        indices = numpy.searchsorted(xdata, singularities_arr)

        n = len(xdata)
        triple_mask = (indices > 1) & (indices < n - 1)
        new_size = n + len(indices) + 2 * triple_mask.sum()

        ylim = self._axis.get_ylim()
        ylim_range = abs(ylim[1] - ylim[0])
        ydata_range = numpy.nanmax(ydata) - numpy.nanmin(ydata)
        inf_value = max(ylim_range * 1.5, ydata_range * 1.5) * 2
        epsilon = (xdata[1] - xdata[0]) * 0.01

        # shift indices due to previous insertions
        shifts = numpy.cumsum(1 + 2 * triple_mask) - (1 + 2 * triple_mask)
        target_indices = indices + shifts

        triple_idxs = indices[triple_mask]
        triple_targets = target_indices[triple_mask]
        triple_values = singularities_arr[triple_mask]

        data_mask = numpy.ones(new_size, dtype=bool)
        data_mask[target_indices] = False
        data_mask[triple_targets + 1] = False
        data_mask[triple_targets + 2] = False

        x_new = numpy.empty(new_size, dtype=float)
        y_new = numpy.empty(new_size, dtype=float)
        x_new[data_mask] = xdata
        y_new[data_mask] = ydata

        left = numpy.sign(ydata[triple_idxs - 1] - ydata[triple_idxs - 2])
        right = -numpy.sign(ydata[triple_idxs + 1] - ydata[triple_idxs])
        inf_values = inf_value + ydata[triple_idxs]

        x_new[triple_targets] = triple_values - epsilon
        x_new[triple_targets + 1] = numpy.nan
        x_new[triple_targets + 2] = triple_values + epsilon

        y_new[triple_targets] = left * inf_values
        y_new[triple_targets + 1] = numpy.nan
        y_new[triple_targets + 2] = right * inf_values

        single_targets = target_indices[~triple_mask]
        x_new[single_targets] = numpy.nan
        y_new[single_targets] = numpy.nan

        return x_new, y_new


class TextItemArtistWrapper(ItemArtistWrapper):
    """Wrapper for TextItem."""

    __gtype_name__ = "GraphsTextItemArtistWrapper"

    @GObject.Property(type=float, default=12)
    def size(self) -> float:
        """Get size property."""
        return self._artist.get_fontsize()

    @size.setter
    def size(self, size: float) -> None:
        """Set size property."""
        self._artist.set_fontsize(size)

    @GObject.Property(type=int, default=0, minimum=0, maximum=360)
    def rotation(self) -> int:
        """Get rotation property."""
        return self._artist.get_rotation()

    @rotation.setter
    def rotation(self, rotation: int) -> None:
        """Set rotation property."""
        self._artist.set_rotation(rotation)

    @GObject.Property(type=str, default="")
    def text(self) -> str:
        """Get text property."""
        return self._artist.get_text()

    @text.setter
    def text(self, text: str) -> None:
        """Set text property."""
        self._artist.set_text(text)

    @GObject.Property(type=float, default=0)
    def xanchor(self) -> float:
        """Get xanchor property."""
        return self._artist.get_position()[0]

    @xanchor.setter
    def xanchor(self, xanchor: float) -> None:
        """Set xanchor property."""
        self._artist.set_position((xanchor, self.props.yanchor))

    @GObject.Property(type=float, default=0)
    def yanchor(self) -> float:
        """Get yanchor property."""
        return self._artist.get_position()[1]

    @yanchor.setter
    def yanchor(self, yanchor: float) -> None:
        """Set yanchor property."""
        self._artist.set_position((self.props.xanchor, yanchor))

    def __init__(self, axis: pyplot.axis, item: Graphs.Item):
        super().__init__()
        self._artist = axis.text(
            item.get_xanchor(),
            item.get_yanchor(),
            item.get_text(),
            label=item.get_name(),
            color=item.get_color(),
            alpha=item.get_alpha(),
            fontsize=item.get_size(),
            rotation=item.get_rotation(),
            clip_on=True,
        )
        self._color_artist = self._artist


class MarkerItemArtistWrapper(ItemArtistWrapper):
    """Wrapper for MarkerItem."""

    __gtype_name__ = "GraphsMarkerItemArtistWrapper"

    def __init__(self, axis: pyplot.axis, item: Graphs.Item):
        super().__init__()

        match item.get_direction():
            case Graphs.MarkerDirection.HORIZONTAL:
                self._artist = axis.axhline(
                    y=item.get_anchor(),
                    color=item.get_color(),
                    linestyle=Graphs.python_equation_linestyle_to_style(
                        item.get_linestyle(),
                    ),
                    linewidth=item.get_linewidth(),
                )
            case _:
                raise NotImplementedError

        self._color_artist = self._artist


class FillItemArtistWrapper(ItemArtistWrapper):
    """Wrapper for FillItem."""

    __gtype_name__ = "GraphsFillItemArtistWrapper"
    legend = GObject.Property(type=bool, default=False)

    def _as_tuple(self, holder: Graphs.FillHolder) -> tuple[numpy.ndarray]:
        return (
            utilities.vector_to_ndarray(holder.get_xdata()),
            utilities.vector_to_ndarray(holder.get_lower()),
            utilities.vector_to_ndarray(holder.get_upper()),
        )

    @GObject.Property(type=Graphs.FillHolder, flags=2)
    def data(self) -> Graphs.FillHolder:
        """Write-only property, ignored."""

    @data.setter
    def data(self, data: Graphs.FillHolder) -> None:
        if self._item.is_view_based():
            return
        self._set_paths(*self._as_tuple(data))

    def __init__(self, axis: pyplot.axis, item: Graphs.Item):
        super().__init__()
        self._item = item
        self._axis = axis
        self._view_change_timeout_id = None
        self._view_key = None
        self._view_xdata = None

        self._artist = axis.fill_between(
            *self._as_tuple(item.get_data()),
            label=item.get_name(),
            color=item.get_color(),
            alpha=item.get_alpha(),
        )
        self._color_artist = self._artist
        self._xlim_handler = \
            axis.callbacks.connect("xlim_changed", self._on_view_change)
        self._ylim_handler = \
            axis.callbacks.connect("ylim_changed", self._on_view_change)
        self._bounds_handler = item.connect(
            "bounds-changed",
            self._on_bounds_changed,
        )
        self.set_property("legend", item.get_property("legend"))
        self._on_bounds_changed()

    def disconnect_item(self) -> None:
        """Release the view and item subscriptions on detach."""
        if self._view_change_timeout_id is not None:
            GObject.source_remove(self._view_change_timeout_id)
            self._view_change_timeout_id = None
        self._axis.callbacks.disconnect(self._xlim_handler)
        self._axis.callbacks.disconnect(self._ylim_handler)
        self._item.disconnect(self._bounds_handler)

    def _clamp(self, ydata: numpy.ndarray) -> numpy.ndarray:
        """Resolve infinities to the edge of the visible area."""
        if numpy.all(numpy.isfinite(ydata)):
            return ydata
        low, high = sorted(self._axis.get_ylim())
        span = high - low
        return numpy.clip(ydata, low - span, high + span)

    @staticmethod
    def _get_edge(source, xdata, ydata) -> numpy.ndarray:
        """Get the points of an edge, with steps if its item has stairs."""
        drawstyle = "default"
        if isinstance(source, Graphs.DataItem) \
                and source.get_plottype() == Graphs.DataPlotType.STAIRS:
            drawstyle = "steps-" + source.get_stepposition().value_nick
        return numpy.transpose(STEP_LOOKUP_MAP[drawstyle](xdata, ydata))

    def _set_paths(self, xdata, lower, upper) -> None:
        lower, upper = self._clamp(lower), self._clamp(upper)
        regions = contiguous_regions(numpy.isfinite(lower + upper))
        if not regions:
            return
        region = slice(*regions[0])
        xdata, lower, upper = xdata[region], lower[region], upper[region]
        self._artist.set_paths([numpy.concatenate((
            self._get_edge(self._item.get_lower_source(), xdata, lower),
            self._get_edge(self._item.get_upper_source(), xdata, upper)[::-1],
        ))])
        self._axis.figure.queue_draw()

    def _generate_from_view(self) -> None:
        """Sample the equation bounds across the visible range."""
        x_start, x_stop = self._axis.get_xlim()
        scale = Graphs.scale_from_string(self._axis.get_xscale())

        # recalculate xdata if view has changed
        key = (x_start, x_stop, scale)
        if key != self._view_key:
            self._view_xdata = numpy.array([
                Graphs.get_value_at_fraction(fraction, x_start, x_stop, scale)
                for fraction in numpy.linspace(-1, 2, 5000)
            ])
            self._view_key = key

        self._covered = self._view_xdata[0], self._view_xdata[-1]
        view_vector = utilities.ndarray_to_vector(self._view_xdata)
        lower, upper = self._item.evaluate_bounds(view_vector)
        self._set_paths(
            self._view_xdata,
            utilities.vector_to_ndarray(lower),
            utilities.vector_to_ndarray(upper),
        )

    def _on_bounds_changed(self, *_args) -> None:
        """Redraw after a bound changed, whichever kind it now is."""
        if self._item.is_view_based():
            self._generate_from_view()
        else:
            self._covered = None
            self._set_paths(*self._as_tuple(self._item.get_data()))

    def flush_view_change(self) -> None:
        """Generate pending data now."""
        if self._view_change_timeout_id is not None:
            GObject.source_remove(self._view_change_timeout_id)
            self._timeout_callback()

    def _timeout_callback(self) -> bool:
        if self._wait_for_gesture():
            return True
        self._view_change_timeout_id = None
        self._on_bounds_changed()
        return False

    def _on_view_change(self, *_args) -> None:
        """Debounced view change handler that redraws after a delay."""
        if self._view_change_timeout_id is not None:
            GObject.source_remove(self._view_change_timeout_id)
        self._view_change_timeout_id = \
            GObject.timeout_add(100, self._timeout_callback)
        if self._left_drawn_range():
            self.flush_view_change()
