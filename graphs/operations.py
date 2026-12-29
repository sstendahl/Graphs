# SPDX-License-Identifier: GPL-3.0-or-later
"""Module for data transformations."""
import logging
import math
import re
from gettext import gettext as _

from gi.repository import GLib, Gio, Graphs

from graphs import utilities
from graphs.math import ast

import numpy

import scipy

import sympy
from sympy.abc import k, x, y

_CHANGES_X = ("multiply_x", "center", "fft", "inverse_fft")
_CHANGES_Y = (
    "multiply_y", "normalize", "derivative", "integral", "fft", "inverse_fft",
)


def perform_operation(window: Graphs.Window, name: str) -> None:
    """Perform an operation."""
    interaction_mode = window.get_mode()
    if name == "cut" and interaction_mode != Graphs.Mode.SELECT:
        return
    args = []
    actions_settings = Graphs.Application.get_settings_child("actions")
    if name in ("center", "smoothen"):
        args = [actions_settings.get_enum(name)]
    if name == "smoothen":
        args.append(actions_settings.get_child(name))
    elif "translate" in name or "multiply" in name:
        args.append(window.get_operation_value(name))

    data = window.get_data()
    figure_settings = data.get_figure_settings()

    if hasattr(CommonOperations, name):
        all_success = getattr(CommonOperations, name)(window)
    else:
        all_success = False
        skipped_dates = False
        for item in list(data):
            if not item.get_selected():
                continue
            if isinstance(item, Graphs.EquationItem):
                operations_class = EquationOperations
            elif isinstance(item, Graphs.DataItem):
                operations_class = DataOperations
            else:
                continue
            if _breaks_dates(item, name in _CHANGES_X, name in _CHANGES_Y):
                skipped_dates = True
                continue
            kwargs = {}
            if operations_class is EquationOperations:
                kwargs["used_variables"] = [
                    other.get_variable() for other in data
                    if isinstance(other, Graphs.VariableItem)
                ]
            success, message = operations_class.execute(
                item,
                name,
                figure_settings,
                interaction_mode,
                *args,
                **kwargs,
            )
            if message:
                window.add_toast_string(message)
            all_success = success or all_success
        if skipped_dates:
            window.add_toast_string(
                _("Operation not supported for dates and times"),
            )
    if all_success:
        data.optimize_limits()
        data.add_history_state()


def _breaks_dates(item: Graphs.Item, changes_x: bool, changes_y: bool) -> bool:
    """Check whether changing x or y makes no sense for the dates of item."""
    return (
        changes_x and isinstance(item.get_xunit(), Graphs.DateTimeUnit)
        or changes_y and isinstance(item.get_yunit(), Graphs.DateTimeUnit)
    )


def _changes(expression: str, symbol: sympy.Symbol) -> bool:
    """Check whether a transformation changes the given variable."""
    try:
        return ast.sympify(Graphs.expression_to_ast(expression)) != symbol
    except GLib.Error:
        return False


def get_selected_limits(
    figure_settings: Graphs.FigureSettings,
    interaction_mode: Graphs.Mode,
    position: Graphs.XPosition,
) -> tuple[float, float]:
    """Get the min and max value of the item within the selected range."""
    if position == Graphs.XPosition.BOTTOM:
        min_x = figure_settings.get_min_bottom()
        max_x = figure_settings.get_max_bottom()
        scale = figure_settings.get_bottom_scale()
    else:
        min_x = figure_settings.get_min_top()
        max_x = figure_settings.get_max_top()
        scale = figure_settings.get_top_scale()
    if interaction_mode != Graphs.Mode.SELECT:
        return min_x, max_x
    new_min = Graphs.get_value_at_fraction(
        figure_settings.get_min_selected(),
        min_x,
        max_x,
        scale,
    )
    new_max = Graphs.get_value_at_fraction(
        figure_settings.get_max_selected(),
        min_x,
        max_x,
        scale,
    )
    return new_min, new_max


def _has_pole(values: numpy.ndarray) -> bool:
    """
    Check whether sampled equation values shoot off towards infinity.

    Splits the samples into four sets and compares maximum deviation from the
    median. Near a pole the deviation will differ strongly between sets.
    """
    # Crashes on numpy.max() if one of the sets is empty
    if values.size < 4:
        return False

    deviation = numpy.abs(values - numpy.median(values))
    max_deviations = []
    for start in range(4):
        max_deviations.append(numpy.max(deviation[start::4]))
    return max(max_deviations) > 2 * min(max_deviations)


def _get_y_range(item, settings, mode, scale: Graphs.Scale) -> tuple | None:
    """Get (item, low, high, mask) in axis units, None if there is no data."""
    xposition = item.get_xposition()
    limits = get_selected_limits(settings, mode, xposition)
    mask = None
    if isinstance(item, Graphs.EquationItem):
        if xposition == Graphs.XPosition.BOTTOM:
            xscale = settings.get_bottom_scale()
        else:
            xscale = settings.get_top_scale()
        ydata = utilities.get_xydata(Graphs.math_tools_program_to_data(
            item.get_program(), *limits, 5000, xscale,
        ))[1]
    else:
        xdata, ydata = utilities.get_xydata(item.get_data())
        if mode == Graphs.Mode.SELECT:
            mask = (xdata >= min(limits)) & (xdata <= max(limits))
            ydata = ydata[mask]
    with numpy.errstate(divide="ignore", invalid="ignore"):
        if scale == Graphs.Scale.LOG:
            values = numpy.log10(ydata)
        elif scale == Graphs.Scale.LOG2:
            values = numpy.log2(ydata)
        else:
            values = ydata
    finite = values[numpy.isfinite(values)]
    if finite.size == 0:
        return None
    if isinstance(item, Graphs.EquationItem) and _has_pole(finite):
        # Don't let the spike decide the spacing
        low, high = numpy.percentile(finite, (5, 95))
    else:
        low, high = finite.min(), finite.max()
    return item, float(low), float(high), mask


def _stack(y_ranges: list, scale: Graphs.Scale, move_first: bool) -> list:
    """Get (item, mask, value) for the items of one y-axis."""
    heights = [high - low for _item, low, high, _mask in y_ranges]
    gap = 0.1 * max(heights)
    if gap == 0:  # flat curves, use their distance from zero instead
        levels = [abs(high) for _item, _low, high, _mask in y_ranges]
        gap = 0.1 * max(levels) or 1  # 1 when all lines are y = 0

    log = scale in (Graphs.Scale.LOG, Graphs.Scale.LOG2)
    base = 2 if scale == Graphs.Scale.LOG2 else 10
    decimals = 2 - math.floor(math.log10(gap))
    if log:
        digits = 1 - math.floor(math.log10(base ** (0.01 * gap) - 1))

    old_top = new_top = y_ranges[0][2]
    shifts = []
    for item, low, high, mask in y_ranges if move_first else y_ranges[1:]:
        offset = new_top + max(0, low - old_top) + gap - low
        if not log:
            value = offset = round(offset, decimals)
        else:
            factor = base ** offset
            value = round(factor, digits - math.floor(math.log10(factor)))
            offset = math.log(value, base)
        shifts.append((item, mask, value))
        old_top = max(old_top, high)
        new_top = max(new_top, high + offset)
    return shifts


class CommonOperations():
    """Operations to be performed on all kind of items."""

    @staticmethod
    def custom_transformation(window: Graphs.Window) -> bool:
        """Perform a custom operation on the dataset."""

        def on_accept(_dialog, input_x, input_y, discard):
            data = window.get_data()
            figure_settings = data.get_figure_settings()
            changes_x, changes_y = _changes(input_x, x), _changes(input_y, y)
            skipped_dates = False

            for item in list(data):
                if not item.get_selected():
                    continue
                if isinstance(item, Graphs.EquationItem):
                    operations_class = EquationOperations
                elif isinstance(item, Graphs.DataItem):
                    operations_class = DataOperations
                else:
                    continue
                if _breaks_dates(item, changes_x, changes_y):
                    skipped_dates = True
                    continue
                success, message = operations_class.execute(
                    item,
                    "transform",
                    figure_settings,
                    window.get_mode(),
                    input_x,
                    input_y,
                    discard,
                )
                if message:
                    fail_message = _(
                        "Unable to perform transformation, "
                        "make sure the syntax is correct",
                    )
                    toast = message if success else fail_message
                    window.add_toast_string(toast)

            if skipped_dates:
                window.add_toast_string(
                    _("Operation not supported for dates and times"),
                )
            data.optimize_limits()
            data.add_history_state()

        dialog = Graphs.TransformDialog.new(window)
        dialog.connect("accept", on_accept)
        return False

    @staticmethod
    def combine(window: Graphs.Window) -> bool:
        """Combine the selected data into a new data set."""
        data = window.get_data()
        mode = window.get_mode()
        settings = data.get_figure_settings()

        new_xdata, new_ydata, new_xerr, new_yerr = [], [], [], []
        some_x, some_y = False, False
        units = set()

        for item in data:
            if not item.get_selected():
                continue

            lims = get_selected_limits(settings, mode, item.get_xposition())

            if isinstance(item, Graphs.EquationItem):
                xdata, ydata = utilities.get_xydata(
                    Graphs.math_tools_program_to_data(
                        item.get_program(), *lims, 5000, Graphs.Scale.LINEAR,
                    ),
                )
                new_xerr, new_yerr = None, None
            elif isinstance(item, Graphs.DataItem):
                item_data = item.get_data()
                xdata, ydata = utilities.get_xydata(item_data)
                xerr, yerr = utilities.get_xyerr(item_data)
                if mode == Graphs.Mode.SELECT:
                    startx, stopx = lims
                    # If startx and stopx are not out of range, that is,
                    # if the item data is within the highlight
                    if stopx < min(xdata) or startx > max(xdata):
                        continue
                    mask = numpy.greater_equal(xdata, startx)
                    mask &= numpy.less_equal(xdata, stopx)
                    xdata, ydata = xdata[mask], ydata[mask]
                    xerr = None if xerr is None else xerr[mask]
                    yerr = None if yerr is None else yerr[mask]

                if xerr is not None and new_xerr is not None:
                    new_xerr.append(xerr)
                    some_x = True
                else:
                    new_xerr = None
                if yerr is not None and new_yerr is not None:
                    new_yerr.append(yerr)
                    some_y = True
                else:
                    new_yerr = None
            else:
                continue

            new_xdata.append(xdata)
            new_ydata.append(ydata)
            units.add((item.get_xunit(), item.get_yunit()))

        if not new_xdata or not new_ydata:
            window.add_toast_string(_("No data found in highlighted area"))
            return False

        if len(units) > 1:
            window.add_toast_string(_("Dates and numbers cannot be combined"))
            return False

        if (some_x and new_xerr is None) or (some_y and new_yerr is None):
            msg = _("Some items lack error bars; they will be discarded")
            window.add_toast_string(msg)

        new_xdata = numpy.concatenate(new_xdata)
        idx = numpy.argsort(new_xdata)
        if new_xerr is not None:
            new_xerr = numpy.concatenate(new_xerr)[idx]
        if new_yerr is not None:
            new_yerr = numpy.concatenate(new_yerr)[idx]
        new_item = Graphs.DataItem.new(
            data.get_selected_style_params(),
            utilities.ndarray_to_vector(new_xdata[idx]),
            utilities.ndarray_to_vector(numpy.concatenate(new_ydata)[idx]),
            utilities.ndarray_to_vector(new_xerr),
            utilities.ndarray_to_vector(new_yerr),
        )
        new_item.set_name(_("Combined Data"))
        xunit, yunit = units.pop()
        new_item.set_xunit(xunit)
        new_item.set_yunit(yunit)
        data.add_items([new_item])
        return True

    @staticmethod
    def shift(window: Graphs.Window) -> bool:
        """Stack the selected items vertically, so no two share y values."""
        mode = window.get_mode()
        data = window.get_data()
        settings = data.get_figure_settings()
        scales = settings.get_left_scale(), settings.get_right_scale()
        groups = ([], [])  # (items on left axes, items on right axis)
        skipped_dates = False
        for item in data:
            if item.get_selected() and isinstance(
                item, (Graphs.EquationItem, Graphs.DataItem),
            ):
                if _breaks_dates(item, changes_x=False, changes_y=True):
                    skipped_dates = True
                    continue
                y = int(item.get_yposition())
                y_range = _get_y_range(item, settings, mode, scales[y])
                if y_range is not None:
                    groups[y].append(y_range)
        if skipped_dates:
            window.add_toast_string(
                _("Operation not supported for dates and times"),
            )
        if not any(groups):
            if mode == Graphs.Mode.SELECT and not skipped_dates:
                msg = _("No data found within the highlighted area")
                window.add_toast_string(msg)
            return False

        shifts = [
            (shift, scale) for group, scale in zip(groups, scales) if group
            for shift in _stack(
                group, scale, len(group) == 1 or mode == Graphs.Mode.SELECT,
            )
        ]
        for (item, mask, value), scale in shifts:
            log = scale in (Graphs.Scale.LOG, Graphs.Scale.LOG2)
            if isinstance(item, Graphs.EquationItem):
                equation = Graphs.ast_to_expression(item.get_equation())
                if not log:
                    equation = f"({equation}) + {value!r}"
                else:
                    equation = f"{value!r} * ({equation})"
                item.set_equation(Graphs.PythonHelper.simplify_expression(
                    Graphs.expression_to_ast(equation),
                ))
                continue
            holder = item.get_data()
            xdata, ydata = utilities.get_xydata(holder)
            xerr, yerr = utilities.get_xyerr(holder)
            mask = slice(None) if mask is None else mask
            ydata = ydata.copy()
            if not log:
                ydata[mask] += value
            else:
                ydata[mask] *= value
                if yerr is not None:
                    # Scale the error bars with the data. get_xyerr returns a
                    # read-only version of the item's data, so use copy instead
                    yerr = yerr.copy()
                    yerr[mask] *= value
            holder = Graphs.DataHolder.new(
                utilities.ndarray_to_vector(xdata),
                utilities.ndarray_to_vector(ydata),
                utilities.ndarray_to_vector(xerr),
                utilities.ndarray_to_vector(yerr),
            )
            item.set_data(holder)
        return True


def _get_general_case(equation):
    """Get the general form an equation takes for most variable values."""
    if not isinstance(equation, sympy.Basic):
        return equation

    def pick(piecewise):
        if any(condition.has(x) for _case, condition in piecewise.args):
            return piecewise
        for case, condition in piecewise.args:
            if not isinstance(condition, sympy.Eq):
                return case
        return piecewise.args[-1][0]

    return equation.replace(
        lambda expression: isinstance(expression, sympy.Piecewise), pick,
    )


def _exact(expression: sympy.Expr) -> sympy.Expr:
    """
    Replace floats by rationals.

    Needed for equations parsed with float numbers, which sympy has trouble
    with evaluating in certain cases.
    """
    return sympy.nsimplify(expression, rational=True)


def _get_constant_name(used: list[str]) -> str:
    """Get a name for a constant of integration that is not in use."""
    name = "c"
    index = 0
    while name in used:
        index += 1
        name = f"c{index}"
    return name


class EquationOperations():
    """Operations to be performed on equation items."""

    @staticmethod
    def execute(
        item: Graphs.EquationItem,
        name: str,
        figure_settings: Graphs.FigureSettings,
        _interaction_mode: Graphs.Mode,
        *args,
        used_variables: list[str] = (),
    ) -> tuple[bool, str]:
        """Execute the operation on the given item."""
        old_limits = figure_settings.get_limits().values()
        try:
            callback = getattr(EquationOperations, name)
            if name in ("normalize", "center", "transform"):
                xindex = item.get_xposition() * 2
                values = {
                    sympy.Symbol(variable): item.get_variable_value(variable)
                    for variable in item.get_variables()
                }
                args = [
                    (old_limits[xindex], old_limits[xindex + 1]),
                    values,
                ] + list(args)
            equation = ast.sympify(item.get_equation())
            equation = _get_general_case(callback(equation, *args))
            variables = item.get_variables()
            constant = None
            if name == "integral":
                constant = _get_constant_name(
                    list(used_variables) + variables,
                )
                equation += sympy.Symbol(constant)
                variables.append(constant)
            try:
                text = str(equation)
                equation = Graphs.expression_to_ast(text)
                valid = Graphs.math_tools_validate_expression(equation, True)
                for variable in Graphs.get_free_variables(equation):
                    valid = valid and variable in variables
            except GLib.Error:
                valid = False
            if not valid:
                message = _(
                    "The operation on {name} "
                    "did not result in a plottable equation",
                ).format(name=item.get_name())
                return False, message
            if constant is not None:
                # Start at zero, so the curve is not shifted
                item.set_variable_value(constant, 0)
            item.set_equation(equation)
        except (
            NotImplementedError, AttributeError, KeyError, TypeError,
            RecursionError,
        ):
            return False, _("Operation not supported for equations.")
        return True, ""

    @staticmethod
    def translate_x(equation: sympy.Expr, offset: float) -> sympy.Expr:
        """Translate all selected data on the x-axis."""
        return equation.subs(x, x - offset)

    @staticmethod
    def translate_y(equation: sympy.Expr, offset: float) -> sympy.Expr:
        """Translate all selected data on the y-axis."""
        return equation + offset

    @staticmethod
    def multiply_x(equation: sympy.Expr, multiplier: float) -> sympy.Expr:
        """Multiply all selected data on the x-axis."""
        return equation.subs(x, x / multiplier)

    @staticmethod
    def multiply_y(equation: sympy.Expr, multiplier: float) -> sympy.Expr:
        """Multiply all selected data on the y-axis."""
        return equation * multiplier

    @staticmethod
    def normalize(
        equation: sympy.Expr,
        limits: tuple[float, float],
        values: dict,
    ) -> sympy.Expr:
        """Normalize all selected data."""
        domain = sympy.Interval(*limits)
        bound = _exact(equation.subs(values))
        try:
            magnitude = float(sympy.maximum(bound, x, domain))
        except (
            TypeError, ValueError, NotImplementedError, OverflowError,
            RecursionError,
        ):
            magnitude = numpy.nan
        if not numpy.isfinite(magnitude) or magnitude <= 0:
            _xdata, ydata = utilities.equation_to_data(
                Graphs.expression_to_ast(str(bound)),
                limits,
            )
            magnitude = numpy.max(numpy.abs(ydata), initial=0)
        if magnitude == 0:
            return equation
        return equation / magnitude

    @staticmethod
    def center(
        equation: sympy.Expr,
        limits: tuple[float, float],
        values: dict,
        center_maximum: int,
    ) -> sympy.Expr:
        """
        Center all selected data.

        Depending on the key, will center either on the middle coordinate, or
        on the maximum value of the data
        """
        low, high = limits
        if center_maximum == 0:  # Center at maximum Y
            bound = _exact(equation.subs(values))
            derivative = sympy.diff(bound, x)
            try:
                critical_points = sympy.solveset(
                    derivative,
                    x,
                    domain=sympy.Interval(low, high),
                )
            except (NotImplementedError, ValueError, RecursionError):
                critical_points = sympy.EmptySet

            candidates = [low, high]
            if isinstance(critical_points, sympy.FiniteSet):
                for point in critical_points:
                    try:
                        candidates.append(float(point))
                    except TypeError:
                        continue

            # Only compare real heights, sqrt(x) is complex for x < 0
            heights = {}
            for candidate in candidates:
                height = complex(bound.subs(x, candidate).evalf())
                if height.imag == 0 and numpy.isfinite(height.real):
                    heights[candidate] = height.real
            if not heights:
                raise NotImplementedError
            middle_value = max(heights, key=heights.get)
        elif center_maximum == 1:  # Center at middle
            middle_value = sympy.Rational(1, 2) * (low + high)
        return equation.subs(x, x + middle_value)

    @staticmethod
    def derivative(equation: sympy.Expr) -> sympy.Expr:
        """Calculate derivative of all selected data."""
        return sympy.diff(equation, x)

    @staticmethod
    def integral(equation: sympy.Expr) -> sympy.Expr:
        """Calculate indefinite integral of all selected data."""
        return sympy.integrate(equation, x)

    @staticmethod
    def fft(equation: sympy.Expr) -> sympy.Expr:
        """Perform Fourier transformation on all selected data."""
        equation = sympy.fourier_transform(equation, x, k)
        return equation.subs(k, x)

    @staticmethod
    def inverse_fft(equation: sympy.Expr) -> sympy.Expr:
        """Perform Inverse Fourier transformation on all selected data."""
        equation = sympy.fourier_transform(equation, x, k)
        return equation.subs(k, x)

    @staticmethod
    def transform(
        equation: sympy.Expr,
        limits: tuple[float, float],
        values: dict,
        input_x: str,
        input_y: str,
        _discard: bool,
    ) -> str:
        """Perform custom transformation."""
        xdata, ydata = utilities.equation_to_data(
            Graphs.expression_to_ast(str(equation.subs(values))),
            limits,
        )
        local_dict = {
            "x": xdata,
            "y": ydata,
            "x_min": min(xdata),
            "x_max": max(xdata),
            "y_min": min(ydata),
            "y_max": max(ydata),
            "counts": len(xdata),
            "x_mean": numpy.mean(xdata),
            "y_mean": numpy.mean(ydata),
            "x_std": numpy.std(xdata),
            "y_std": numpy.std(ydata),
            "x_median": numpy.median(xdata),
            "y_median": numpy.median(ydata),
            "x_sum": sum(xdata),
            "y_sum": sum(ydata),
        }

        for key, value in local_dict.items():
            if key not in ("x", "y"):
                input_x = input_x.lower().replace(key, str(value))
                input_y = input_y.lower().replace(key, str(value))

        equation = re.sub(
            r"(?<![A-Za-z0-9_])x(?![A-Za-z0-9_])",
            lambda _match: f"({input_x})",
            str(equation),
        )
        return input_y.lower().replace("y", str(equation))


class DataOperations():
    """Operations to be performed on data items."""

    @staticmethod
    def execute(
        item: Graphs.DataItem,
        name: str,
        figure_settings: Graphs.FigureSettings,
        interaction_mode: Graphs.Mode,
        *args,
    ) -> tuple[bool, str]:
        """Execute the operation on the given item."""
        data = item.get_data()
        orig_xdata = data.get_xdata()
        orig_ydata = data.get_ydata()
        orig_xerr = data.get_xerr()
        orig_yerr = data.get_yerr()
        xdata, ydata = orig_xdata, orig_ydata
        xerr, yerr = orig_xerr, orig_yerr

        if interaction_mode == Graphs.Mode.SELECT:
            startx, stopx = get_selected_limits(
                figure_settings,
                interaction_mode,
                item.get_xposition(),
            )
            mask = orig_xdata.mask_between(startx, stopx)
            # If startx and stopx are not out of range, that is,
            # if the item data is within the highlight
            if mask.is_empty():
                return False, _("No data found within the highlighted area")
            xdata = orig_xdata.masked(mask)
            ydata = orig_ydata.masked(mask)

        try:
            callback = getattr(DataOperations, name)
            message = ""
            new_xdata, new_ydata, sort, discard = callback(xdata, ydata, *args)
            xdata, ydata = new_xdata, new_ydata
        except NotImplementedError:
            return False, _("Operation not supported for data items")
        # May run into this exception for custom transformations:
        except (RuntimeError, ValueError, KeyError, SyntaxError) as exception:
            message = _("{name}: Error performing the operation")
            return False, message.format(name=exception.__class__.__name__)
        if interaction_mode == Graphs.Mode.SELECT:
            if discard:
                logging.debug("Discard is true")
                message = _(
                    "Data that was outside of the highlighted area has"
                    " been discarded",
                )
                if orig_xerr is not None:
                    xerr = orig_xerr.masked(mask, False)
                if orig_yerr is not None:
                    yerr = orig_yerr.masked(mask, False)
            elif new_xdata is None:  # If cut action was performed
                xdata = orig_xdata.masked(mask, True)
                ydata = orig_ydata.masked(mask, True)
                if orig_xerr is not None:
                    xerr = orig_xerr.masked(mask, True)
                if orig_yerr is not None:
                    yerr = orig_yerr.masked(mask, True)
            else:
                logging.debug("Discard is false")
                xdata = orig_xdata.copy()
                xdata.set_masked(mask, new_xdata)
                ydata = orig_ydata.copy()
                ydata.set_masked(mask, new_ydata)
        if sort and orig_xdata.is_sorted():
            xdata, ydata, xerr, yerr = \
                Graphs.math_tools_sort_data(xdata, ydata, xerr, yerr)
        holder = Graphs.DataHolder.new(xdata, ydata, xerr, yerr)
        item.set_data(holder)
        return True, message

    @staticmethod
    def translate_x(
        xdata: Graphs.Vector,
        ydata: Graphs.Vector,
        offset: float,
    ) -> tuple[Graphs.Vector, Graphs.Vector, bool, bool]:
        """
        Translate all selected data on the x-axis.

        Amount to be shifted is equal to the value in the translate_x entry
        widget.
        Will show a toast if a ValueError is raised, typically when a user
        entered an invalid number (e.g. comma instead of point separators)
        """
        xdata = xdata.copy()
        xdata.add_constant(offset)
        return xdata, ydata, True, False

    @staticmethod
    def translate_y(
        xdata: Graphs.Vector,
        ydata: Graphs.Vector,
        offset: float,
    ) -> tuple[Graphs.Vector, Graphs.Vector, bool, bool]:
        """
        Translate all selected data on the y-axis.

        Amount to be shifted is equal to the value in the translate_y entry
        widget.
        Will show a toast if a ValueError is raised, typically when a user
        entered an invalid number (e.g. comma instead of point separators)
        """
        ydata = ydata.copy()
        ydata.add_constant(offset)
        return xdata, ydata, False, False

    @staticmethod
    def multiply_x(
        xdata: Graphs.Vector,
        ydata: Graphs.Vector,
        multiplier: float,
    ) -> tuple[Graphs.Vector, Graphs.Vector, bool, bool]:
        """
        Multiply all selected data on the x-axis.

        Amount to be multiplied is equal to the value in the multiply_x entry
        widget
        Will show a toast if a ValueError is raised, typically when a user
        entered an invalid number (e.g. comma instead of point separators)
        """
        xdata = xdata.copy()
        xdata.multiply_constant(multiplier)
        return xdata, ydata, True, False

    @staticmethod
    def multiply_y(
        xdata: Graphs.Vector,
        ydata: Graphs.Vector,
        multiplier: float,
    ) -> tuple[Graphs.Vector, Graphs.Vector, bool, bool]:
        """
        Multiply all selected data on the y-axis.

        Amount to be multiplied is equal to the value in the multiply_y entry
        widget
        Will show a toast if a ValueError is raised, typically when a user
        entered an invalid number (e.g. comma instead of point separators)
        """
        ydata = ydata.copy()
        ydata.multiply_constant(multiplier)
        return xdata, ydata, False, False

    @staticmethod
    def normalize(
        xdata: Graphs.Vector,
        ydata: Graphs.Vector,
    ) -> tuple[Graphs.Vector, Graphs.Vector, bool, bool]:
        """Normalize all selected data."""
        ydata_arr = utilities.vector_to_ndarray(ydata)
        magnitude = numpy.nanmax(ydata_arr)
        if not magnitude > 0:
            magnitude = numpy.nanmax(numpy.abs(ydata_arr))
        if not magnitude > 0:
            return xdata, ydata, False, False
        ydata = ydata.copy()
        ydata.multiply_constant(1 / magnitude)
        return xdata, ydata, False, False

    @staticmethod
    def smoothen(
        xdata: Graphs.Vector,
        ydata: Graphs.Vector,
        smooth_type: int,
        settings: Gio.Settings,
    ) -> tuple[Graphs.Vector, Graphs.Vector, bool, bool]:
        """Smoothen y-data."""
        ydata_arr = utilities.vector_to_ndarray(ydata)
        if smooth_type == 0:
            minimum = settings.get_int("savgol-polynomial") + 1
            window_percentage = settings.get_int("savgol-window") / 100
            length = xdata.get_length()
            window = max(minimum, int(length * window_percentage))
            new_ydata = scipy.signal.savgol_filter(
                ydata_arr,
                window,
                settings.get_int("savgol-polynomial"),
            )
        elif smooth_type == 1:
            box_points = settings.get_int("moving-average-box")
            box = numpy.ones(box_points)
            new_ydata = numpy.convolve(ydata_arr, box, mode="same") \
                / numpy.convolve(numpy.ones_like(ydata_arr), box, mode="same")
        new_ydata = utilities.ndarray_to_vector(new_ydata)
        return xdata, new_ydata, False, False

    @staticmethod
    def center(
        xdata: Graphs.Vector,
        ydata: Graphs.Vector,
        center_maximum: int,
    ) -> tuple[Graphs.Vector, Graphs.Vector, bool, bool]:
        """
        Center all selected data.

        Depending on the key, will center either on the middle coordinate, or
        on the maximum value of the data
        """
        if center_maximum == 0:  # Center at maximum Y
            middle_value = xdata.get(ydata.minmax_index(False)[2])
        elif center_maximum == 1:  # Center at middle
            middle_value = xdata.midrange()
        xdata = xdata.copy()
        xdata.add_constant(-middle_value)
        return xdata, ydata, True, False

    @staticmethod
    def cut(
        _xdata: Graphs.Vector,
        _ydata: Graphs.Vector,
    ) -> tuple[Graphs.Vector, Graphs.Vector, bool, bool]:
        """Cut selected data over the span that is selected."""
        return None, None, False, False

    @staticmethod
    def derivative(
        xdata: Graphs.Vector,
        ydata: Graphs.Vector,
    ) -> tuple[Graphs.Vector, Graphs.Vector, bool, bool]:
        """Calculate derivative of all selected data."""
        xdata_arr = utilities.vector_to_ndarray(xdata)
        ydata_arr = utilities.vector_to_ndarray(ydata)
        deriv = numpy.gradient(ydata_arr, xdata_arr)
        return xdata, utilities.ndarray_to_vector(deriv), False, True

    @staticmethod
    def integral(
        xdata: Graphs.Vector,
        ydata: Graphs.Vector,
    ) -> tuple[Graphs.Vector, Graphs.Vector, bool, bool]:
        """Calculate indefinite integral of all selected data."""
        integral = scipy.integrate.cumulative_trapezoid(
            utilities.vector_to_ndarray(ydata),
            utilities.vector_to_ndarray(xdata),
            initial=0,
        )
        return xdata, utilities.ndarray_to_vector(integral), False, True

    @staticmethod
    def fft(
        xdata: Graphs.Vector,
        ydata: Graphs.Vector,
    ) -> tuple[Graphs.Vector, Graphs.Vector, bool, bool]:
        """Perform Fourier transformation on all selected data."""
        ydata_arr = utilities.vector_to_ndarray(ydata)
        # Shift the zero frequency to the centre, so that x is ascending
        y_fourier = numpy.fft.fftshift(numpy.fft.fft(ydata_arr)).real
        x_fourier = numpy.fft.fftshift(
            numpy.fft.fftfreq(
                xdata.get_length(),
                xdata.get(1) - xdata.get(0),
            ),
        )
        x_fourier = utilities.ndarray_to_vector(x_fourier)
        y_fourier = utilities.ndarray_to_vector(y_fourier)
        return x_fourier, y_fourier, False, True

    @staticmethod
    def inverse_fft(
        xdata: Graphs.Vector,
        ydata: Graphs.Vector,
    ) -> tuple[Graphs.Vector, Graphs.Vector, bool, bool]:
        """Perform Inverse Fourier transformation on all selected data."""
        xdata_arr = utilities.vector_to_ndarray(xdata)
        ydata_arr = utilities.vector_to_ndarray(ydata)
        if numpy.all(numpy.diff(xdata_arr) > 0):
            ydata_arr = numpy.fft.ifftshift(ydata_arr)
        y_signal = numpy.fft.ifft(ydata_arr).real
        frequency_step = abs(xdata_arr[1] - xdata_arr[0])
        length = xdata.get_length()
        times = Graphs.Vector.arange(length)
        times.multiply_constant(1 / (length * frequency_step))
        y_signal = utilities.ndarray_to_vector(y_signal)
        return times, y_signal, False, True

    @staticmethod
    def transform(
        xdata: Graphs.Vector,
        ydata: Graphs.Vector,
        input_x: str,
        input_y: str,
        discard: bool = False,
    ) -> tuple[Graphs.Vector, Graphs.Vector, bool, bool]:
        """Perform custom transformation."""
        _success, min_xdata, max_xdata = xdata.minmax()
        _success, min_ydata, max_ydata = ydata.minmax()

        ld = {
            "x_min": min_xdata,
            "x_max": max_xdata,
            "y_min": min_ydata,
            "y_max": max_ydata,
            "counts": xdata.get_length(),
            "x_mean": xdata.mean(),
            "y_mean": ydata.mean(),
            "x_std": xdata.std_dev(),
            "y_std": ydata.std_dev(),
            "x_median": xdata.median(),
            "y_median": ydata.median(),
            "x_sum": xdata.sum(),
            "y_sum": ydata.sum(),
        }

        expr_x = ast.sympify(Graphs.expression_to_ast(input_x)).subs(ld)
        expr_y = ast.sympify(Graphs.expression_to_ast(input_y)).subs(ld)

        f_x = sympy.lambdify((x, y), expr_x, modules="scipy")
        f_y = sympy.lambdify((x, y), expr_y, modules="scipy")

        xdata_arr = utilities.vector_to_ndarray(xdata)
        ydata_arr = utilities.vector_to_ndarray(ydata)

        out_x = f_x(xdata_arr, ydata_arr)
        out_y = f_y(xdata_arr, ydata_arr)

        # Constant expressions return a single number
        out_x = numpy.broadcast_to(out_x, xdata_arr.shape)
        out_y = numpy.broadcast_to(out_y, ydata_arr.shape)

        out_x = utilities.ndarray_to_vector(out_x)
        out_y = utilities.ndarray_to_vector(out_y)

        return out_x, out_y, True, discard
