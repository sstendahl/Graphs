# SPDX-License-Identifier: GPL-3.0-or-later
"""Scales Module."""
from datetime import datetime

from matplotlib import dates, scale, ticker, transforms

import numpy


class Log2Scale(scale.LogScale):
    """
    Logarithmic Base 2 Scale.

    Small utility for implementing logarithmic base 2 scaling easily using
    the scale name system.
    """

    name = "log2"

    def __init__(self, axis, *args, **kwargs):
        kwargs["base"] = 2
        super().__init__(axis, *args, **kwargs)


class RadiansScale(scale.LinearScale):
    """Radians Scale."""

    name = "radians"

    def set_default_locators_and_formatters(self, axis):
        """Handle locators and formatters."""
        super().set_default_locators_and_formatters(axis)
        axis.set_major_formatter(
            ticker.FuncFormatter(lambda x, _pos=None: f"{x / numpy.pi:.3g}π"),
        )
        axis.set_major_locator(RadianLocator())


class SquareRootScale(scale.ScaleBase):
    """Class for generating custom square root scale."""

    name = "squareroot"

    def set_default_locators_and_formatters(self, axis):
        """Handle locators and formatters."""
        axis.set_major_locator(CustomScaleLocator())
        axis.set_minor_locator(CustomScaleLocator(is_minor=True))
        axis.set_major_formatter(ticker.ScalarFormatter())
        axis.set_minor_formatter(ticker.NullFormatter())

    def limit_range_for_scale(self, vmin, vmax, _minpos):
        """Limit scale range."""
        return max(0, vmin), vmax

    class SquareRootTransform(transforms.Transform):
        """The transform to convert from linear to square root scale."""

        input_dims = 1  # Amount of input params in transform
        output_dims = 1  # Amount of output params in transform
        is_separable = True  # Seperable in X and Y dimension

        def transform_non_affine(self, a):
            """Transform data."""
            # Don't spam about invalid divide by zero errors
            with numpy.errstate(divide="ignore", invalid="ignore"):
                return numpy.array(a)**0.5

        def inverted(self):
            """Get the inverse transform."""
            return SquareRootScale.InvertedSquareRootTransform()

    class InvertedSquareRootTransform(transforms.Transform):
        """Inverse transform to convert from square root to linear scale."""

        input_dims = 1  # Amount of input params in transform
        output_dims = 1  # Amount of output params in transform
        is_separable = True  # Seperable in X and Y dimension

        def transform_non_affine(self, a):
            """Transform data."""
            # Don't spam about invalid divide by zero errors
            with numpy.errstate(divide="ignore", invalid="ignore"):
                return numpy.array(a)**2

        def inverted(self):
            """Get the inverse transform."""
            return SquareRootScale.SquareRootTransform()

    def get_transform(self):
        """Get the transform."""
        return self.SquareRootTransform()


class InverseScale(scale.ScaleBase):
    """Inverse scale."""

    name = "inverse"

    def set_default_locators_and_formatters(self, axis):
        """Handle locators and formatters."""
        axis.set_major_locator(InverseLocator())
        axis.set_minor_locator(InverseLocator(is_minor=True))
        axis.set_major_formatter(ticker.ScalarFormatter())
        axis.set_minor_formatter(ticker.NullFormatter())

    def limit_range_for_scale(self, vmin, vmax, minpos):
        """Limit scale range."""
        if not numpy.isfinite(minpos):
            minpos = max(vmin, vmax) / 10 if max(vmin, vmax) > 0 else 1e-300
        return (
            minpos if vmin <= 0 else vmin,
            minpos if vmax <= 0 else vmax,
        )

    def get_transform(self):
        """Get the transform."""
        return InverseScale.InverseTransform()

    class InverseTransform(transforms.Transform):
        """The transform to invert the scaling on the axis."""

        input_dims = 1
        output_dims = 1
        is_separable = True
        has_inverse = True

        def inverted(self):
            """Get the inverse transform."""
            return InverseScale.InverseTransform()

        def transform_non_affine(self, a):
            """Transform data."""
            # Don't spam about invalid divide by zero errors
            with numpy.errstate(divide="ignore", invalid="ignore"):
                return 1 / numpy.array(a)


def _round_step(n: int) -> float:
    """Get the nth value of the 1, 2, 5, 10, ... sequence."""
    exponent, index = divmod(n, 3)
    return (1, 2, 5)[index] * 10.0**exponent


def _round_up(value: float) -> float:
    """Round up to one significant digit."""
    power = 10.0**numpy.floor(numpy.log10(value))
    return numpy.ceil(value / power * (1 - 1e-12)) * power


class InverseLocator(ticker.Locator):
    """Find tick positions with round values on the inverse scale."""

    def __init__(self, is_minor: bool = False):
        self.is_minor = is_minor

    def __call__(self):
        """Get tick values."""
        vmin, vmax = self.axis.get_view_interval()
        return self.tick_values(vmin, vmax)

    def tick_values(self, vmin, vmax):
        """Get tick values."""
        vmin, vmax = sorted((vmin, vmax))
        if not 0 < vmin < vmax < numpy.inf:
            return []
        numticks = 9 if self.axis is None else self.axis.get_tick_space()
        spacing = (1 / vmin - 1 / vmax) / numpy.clip(numticks, 2, 9)

        # Close to infinity, steps get larger than x itself
        far = 1 / (4 * spacing)
        if vmax < far / 4:
            ticks = self._stepped_ticks(vmin, vmax, spacing)
        else:
            ticks = self._stepped_ticks(min(vmin, far / 4), far, spacing)
        if vmax >= far / 4 and ticks and not self.is_minor:
            reciprocal = 1 / ticks[-1] - spacing
            while reciprocal > 0 and ticks[-1] < vmax:
                ticks.append(_round_up(1 / reciprocal))
                reciprocal = 1 / ticks[-1] - spacing

        ticks = numpy.array(ticks)
        return self.raise_if_exceeds(ticks[(ticks >= vmin) & (ticks <= vmax)])

    def _stepped_ticks(self, low, high, spacing) -> list:
        """Get ticks at multiples of round steps that grow with x**2."""
        target = spacing * low**2
        if not 0 < target < numpy.inf:
            return []
        n = 3 * int(numpy.floor(numpy.log10(target)))
        while _round_step(n) < target:
            n += 1
        while _round_step(n - 1) >= target:
            n -= 1

        ticks = []
        while True:
            previous_step, step = _round_step(n - 1), _round_step(n)
            start = numpy.sqrt(previous_step / spacing)
            end = min(numpy.sqrt(step / spacing), high)
            if start > high:
                return ticks
            if self.is_minor:
                step /= 4 if n % 3 == 1 else 5
            else:
                # Avoid e.g. 14 and 15 where steps of 2 change to 5
                start = (start // previous_step + 1) * previous_step
            start = max(start, low)
            ticks.extend(
                numpy.arange(numpy.ceil(start / step), end // step + 1) * step,
            )
            n += 1


class CustomScaleLocator(ticker.MaxNLocator):
    """Dynamically find tick positions on custom scales."""

    def __init__(self, is_minor=False):
        self.is_minor = is_minor

    @property
    def numticks(self):
        """Get number of ticks."""
        if self.axis is not None:
            numticks = max(1, self.axis.get_tick_space() - 4)
            # Amount of ticks is set between 3 and 9
            self._numticks = numpy.clip(numticks, 3, 9)
        else:
            self._numticks = 9
        if self.is_minor:
            # Amount of minor ticks is equal to amount of major ticks
            # times (N+1) minus N. Where N is the amount of minor ticks
            # in between the major ticks.
            self._numticks = len(self.axis.get_majorticklocs()) * 4 - 3
        return self._numticks

    @numticks.setter
    def numticks(self, numticks):
        """Set number of ticks."""
        self._numticks = numticks

    def tick_values(self, vmin, vmax):
        """Get tick values."""
        vmin, vmax = transforms.nonsingular(vmin, vmax, expander=0.05)
        vmin, vmax = min(vmin, vmax), max(vmin, vmax)  # Swap values if needed
        lin_tick_pos = numpy.linspace(vmin, vmax, self.numticks)
        lin_tick_pos = lin_tick_pos[lin_tick_pos != 0]  # Remove zeroes
        if self.axis.get_scale() == "squareroot":
            tick_pos = lin_tick_pos**2
        elif self.axis.get_scale() == "inverse":
            tick_pos = 1 / lin_tick_pos
        else:
            raise ValueError("Wrong locator for the axis type")
        tick_pos = tick_pos * ((vmax - vmin) / (max(tick_pos) - min(tick_pos)))
        tick_pos *= 2 if self.axis.get_scale() == "squareroot" else 1
        return tick_pos


class RadianLocator(ticker.MultipleLocator):
    """
    Dynamically place tick positions on radian scale.

    Places ticks at a distance of pi if there's between 4 and 8 ticks
    Otherwise it places ticks at a distance of 2pi if reasonable, or with
    a multiple of 5 pi such that a number between 3 and 8 ticks are placed
    At smaller values, the distances between the ticks are a power of 2,
    multiplied by pi. e.g. (1/2)pi, (1/4)pi, (1/8)pi etc..
    """

    def __init__(self):
        super().__init__(base=self.base)

    def tick_values(self, vmin, vmax):
        """Get tick values."""
        if vmax < vmin:
            vmin, vmax = vmax, vmin

        self._edge = ticker._Edge_integer(self.base, 0)
        step = self._edge.step
        vmin -= self._offset
        vmax -= self._offset
        vmin = self._edge.ge(vmin) * step
        n = (vmax - vmin + 0.001 * step) // step
        locs = vmin - step + numpy.arange(n + 3) * step + self._offset
        return self.raise_if_exceeds(locs)

    @property
    def base(self):
        """Get base."""
        if self.axis is None:
            return numpy.pi

        vmin, vmax = self.axis.get_view_interval()
        distance = numpy.pi
        # Amount of ticks if we use a multiple of pi
        num_ticks = (vmax - vmin) / distance
        # Desired amount of ticks, should be between 3 and 8
        numticks_goal = max(1, self.axis.get_tick_space() - 4)
        numticks_goal = numpy.clip(numticks_goal, 3, 7)
        ratio = num_ticks / numticks_goal
        if num_ticks > 8:
            if ratio < 2:  # Use a distance of 2pi if reasonable
                return distance * 2
            # Make sure ratio is never rounded to 0:
            ratio = 5 if round(ratio / 5) == 0 else ratio
            return distance * round(ratio / 5) * 5
        if num_ticks < 4:
            ratio = num_ticks / numticks_goal
            exponent = int(numpy.log2(abs(ratio)))
            result = 2**exponent  # Return distance as a power of 2
            return distance * result
        return distance


class DateLocator(dates.AutoDateLocator):
    """Locate dates, keeping the view within the years matplotlib supports."""

    def nonsingular(self, vmin, vmax):
        """Expand a range of zero and keep it within the years 1 to 9999."""
        vmin, vmax = super().nonsingular(vmin, vmax)
        first = dates.date2num(datetime(1, 1, 1))
        last = dates.date2num(datetime(9999, 12, 31))
        width = min(vmax - vmin, last - first)
        vmin = min(max(vmin, first), last - width)
        return vmin, vmin + width


def register_scales():
    """Register custom scales."""
    scale.register_scale(Log2Scale)
    scale.register_scale(RadiansScale)
    scale.register_scale(SquareRootScale)
    scale.register_scale(InverseScale)
