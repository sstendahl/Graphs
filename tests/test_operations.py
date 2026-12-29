# SPDX-License-Identifier: GPL-3.0-or-later
"""Tests for operations."""
from gi.repository import Graphs

from graphs import utilities
from graphs.operations import DataOperations

import pytest

XDATA = Graphs.Vector.new([0, 1, 4, 5, 7, 8, 12, 3])  # no duplicate x values
YDATA = Graphs.Vector.new([5, 2, 7, 1, 31, 5, 123, 156])


def _assert_change(old: Graphs.Vector, new: Graphs.Vector, callback):
    old_arr = utilities.vector_to_ndarray(old)
    new_arr = utilities.vector_to_ndarray(new)
    assert all(n == callback(o) for o, n in zip(old_arr, new_arr))


@pytest.mark.parametrize("maximum", [156, 49, 0.3])
def test_normalize(maximum):
    """Test if normalize scales ydata to a maximum value of exactly 1."""
    # 49 * (1 / 49) is not 1
    _xdata, ydata, _sort, _discard = DataOperations.normalize(
        Graphs.Vector.new([1, 2, 3]),
        Graphs.Vector.new([0, maximum, maximum / 2]),
    )
    ydata_arr = utilities.vector_to_ndarray(ydata)
    assert ydata_arr == pytest.approx([0, 1, 0.5], rel=1e-6)


def test_translate_x():
    """Test if translate_x shifts all x values by the given offset."""
    xdata, ydata, _sort, _discard = DataOperations.translate_x(
        XDATA, YDATA, 15,
    )
    _assert_change(XDATA, xdata, lambda x: x + 15)


def test_translate_y():
    """Test if translate_y shifts all y values by the given offset."""
    xdata, ydata, _sort, _discard = DataOperations.translate_y(
        XDATA, YDATA, 15,
    )
    _assert_change(YDATA, ydata, lambda y: y + 15)


def test_multiply_x():
    """Test if multiply_x scales all x values by the given multiplier."""
    xdata, ydata, _sort, _discard = DataOperations.multiply_x(XDATA, YDATA, 15)
    _assert_change(XDATA, xdata, lambda x: x * 15)


def test_multiply_y():
    """Test if multiply_y scales all y values by the given multiplier."""
    xdata, ydata, _sort, _discard = DataOperations.multiply_y(XDATA, YDATA, 15)
    _assert_change(YDATA, ydata, lambda y: y * 15)


def test_center_at_maximum():
    """Test if center places the x of the maximum y value at zero."""
    xdata, ydata, _sort, _discard = DataOperations.center(XDATA, YDATA, 0)
    y_max_index = YDATA.minmax_index()[2]
    assert xdata.get(y_max_index) == 0


def test_center_at_middle():
    """Test if center places the midpoint of the x range at zero."""
    xdata, ydata, _sort, _discard = DataOperations.center(XDATA, YDATA, 1)
    midrange = XDATA.midrange()
    _assert_change(XDATA, xdata, lambda x: x - midrange)


def test_derivative():
    """Test if derivative returns the correct gradient at each point."""
    xdata = Graphs.Vector.new([1, 2, 3, 4, 5])
    ydata = Graphs.Vector.new([5, 10, 15, 10, 5])
    _, y_new, _sort, _discard = DataOperations.derivative(xdata, ydata)
    assert y_new.get_length() == xdata.get_length()
    y_new_arr = utilities.vector_to_ndarray(y_new)
    assert y_new_arr == pytest.approx([5, 5, 0, -5, -5], rel=1e-6)


def test_integral():
    """Test if integral returns the correct cumulative area at each point."""
    xdata = Graphs.Vector.new([1, 2, 3, 4, 5])
    ydata = Graphs.Vector.new([5, 10, 15, 10, 5])
    x_new, y_new, _sort, _discard = DataOperations.integral(xdata, ydata)
    assert y_new.get_length() == xdata.get_length()
    y_new_arr = utilities.vector_to_ndarray(y_new)
    assert y_new_arr == pytest.approx([0, 7.5, 20, 32.5, 40], rel=1e-6)


def test_cut_returns_none():
    """Test if cut returns no x and y lists."""
    xdata, ydata, _sort, _discard = DataOperations.cut(XDATA, YDATA)
    assert xdata is None
    assert ydata is None


@pytest.mark.parametrize(
    ("name", "args", "expected"),
    [
        ("derivative", (), [2, 3, 4]),
        # Sorted again, as this reverses the data
        ("transform", ("-x", "y", True), [4, 3, 2]),
        ("cut", (), [0, 1, 5, 6, 7]),
        ("translate_y", (1, ), [0, 1, 2, 3, 4, 5, 6, 7]),
    ],
)
def test_error_bars_with_selection(name, args, expected):
    """Test if points keep their error bars when using a selection."""
    vector = Graphs.Vector.new(range(8))
    item = Graphs.DataItem()
    item.set_data(Graphs.DataHolder.new(vector, vector, vector, vector))
    figure_settings = Graphs.FigureSettings(
        min_bottom=0, max_bottom=10, min_selected=0.15, max_selected=0.45,
    )
    success, _message = DataOperations.execute(
        item, name, figure_settings, Graphs.Mode.SELECT, *args,
    )
    assert success
    data = item.get_data()
    assert data.get_xdata().get_length() == len(expected)
    for error in (data.get_xerr(), data.get_yerr()):
        assert utilities.vector_to_ndarray(error).tolist() == expected


def test_fft_output_length():
    """Test if fft returns arrays of the same length as the input."""
    xdata = Graphs.Vector.new(range(8))
    ydata = Graphs.Vector.new([0, 1, 0, -1, 0, 1, 0, -1])
    x_new, y_new, _sort, _discard = DataOperations.fft(xdata, ydata)
    assert x_new.get_length() == xdata.get_length()
    assert y_new.get_length() == ydata.get_length()


def test_inverse_fft_output_length():
    """Test if inverse_fft returns arrays of the same length as the input."""
    xdata = Graphs.Vector.new(range(8))
    ydata = Graphs.Vector.new([0, 1, 0, -1, 0, 1, 0, -1])
    x_new, y_new, _sort, _discard = DataOperations.inverse_fft(xdata, ydata)
    assert x_new.get_length() == xdata.get_length()
    assert y_new.get_length() == ydata.get_length()
