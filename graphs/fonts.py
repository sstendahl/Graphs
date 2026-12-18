# SPDX-License-Identifier: GPL-3.0-or-later
"""Static copies of variable fonts for export."""
import dataclasses
import functools
import threading
from pathlib import Path

import cairo

from fontTools.ttLib import TTFont, TTLibError
from fontTools.varLib import instancer

from gi.repository import GLib, Pango, PangoCairo

from matplotlib import font_manager
from matplotlib.font_manager import FontProperties
from matplotlib.ft2font import FT2Font

# OpenType widths in percent, for each Pango stretch
WIDTHS = (50, 62.5, 75, 87.5, 100, 112.5, 125, 150, 200)

_sources = {}
_lock = threading.Lock()


def to_pango(font: FontProperties) -> Pango.FontDescription:
    """Get the Pango description of a font."""
    weight = max(round(font.get_weight(), -2), 100)
    stretch = round(font.get_stretch() / 100) - 1
    stretch = min(max(stretch, 0), len(WIDTHS) - 1)
    description = Pango.FontDescription()
    description.set_family(font.get_family()[0])
    description.set_style(getattr(Pango.Style, font.get_style().upper()))
    description.set_weight(Pango.Weight(weight))
    description.set_stretch(Pango.Stretch(stretch))
    description.set_size(round(font.get_size() * Pango.SCALE))
    return description


def from_pango(description: Pango.FontDescription) -> FontProperties:
    """Get the font of a Pango description."""
    return FontProperties(
        family=description.get_family(),
        style=description.get_style().value_nick,
        variant="normal",
        weight=int(description.get_weight()),
        stretch=(int(description.get_stretch()) + 1) * 100,
        size=round(description.get_size() / Pango.SCALE, 2),
    )


@functools.cache
def _get_axes(path: Path) -> dict:
    """Get the axes of a variable font by tag, or none for other fonts."""
    try:
        font = TTFont(path)
    except (OSError, TTLibError):  # Unreadable fonts and font collections
        return {}
    with font:
        if "fvar" not in font:
            return {}
        return {axis.axisTag: axis for axis in font["fvar"].axes}


def _get_location(font: FontProperties) -> tuple[Path, dict]:
    """Get the file matplotlib uses for a font and the location on axes."""
    found = Path(font_manager.findfont(font))
    source = _sources.get(found, found)
    description = to_pango(font)
    wanted = {
        "wght": int(description.get_weight()),
        "wdth": WIDTHS[int(description.get_stretch())],
    }
    location = {}
    for tag, axis in _get_axes(source).items():
        value = wanted.get(tag, axis.defaultValue)
        location[tag] = min(max(value, axis.minValue), axis.maxValue)
    return source, location


@functools.lru_cache(256)
def get_screen_font(font: FontProperties, size: float) -> cairo.ScaledFont:
    """Get the font to draw on screen in size in pixels."""
    _source, location = _get_location(font)
    description = to_pango(font)
    description.set_family(font.get_name())
    description.set_absolute_size(size * Pango.SCALE)
    variations = (f"{tag}={value:g}" for tag, value in location.items())
    description.set_variations(",".join(variations))
    font_map = PangoCairo.FontMap.get_default()
    pango_font = font_map.load_font(font_map.create_context(), description)
    return pango_font.get_scaled_font()


def _make_copy(source: Path, location: dict, path: Path) -> None:
    with TTFont(source) as font:
        instancer.instantiateVariableFont(font, location, inplace=True)
        path.parent.mkdir(parents=True, exist_ok=True)
        font.save(path)


def _add_copy(path: Path, stretch: str | int | None) -> None:
    entry = font_manager.ttfFontProperty(FT2Font(str(path)))
    if stretch is not None:
        entry = dataclasses.replace(entry, stretch=stretch)
    font_manager.fontManager.ttflist.append(entry)
    font_manager.fontManager._findfont_cached.cache_clear()


def use_static_copy(font: FontProperties) -> None:
    """Make sure a font is saved in its weight and width."""
    with _lock:
        source, location = _get_location(font)
        axes = _get_axes(source)
        defaults = {tag: axis.defaultValue for tag, axis in axes.items()}
        if location == defaults:
            return
        version = int(source.stat().st_mtime)
        values = "-".join(f"{value:g}" for value in location.values())
        name = f"{source.stem}-{values}-{version}{source.suffix}"
        cache_dir = Path(GLib.get_user_cache_dir(), "graphs", "fonts")
        copy_path = cache_dir / name
        if copy_path in _sources:
            return
        if not copy_path.exists():
            _make_copy(source, location, copy_path)
        stretch = font.get_stretch() if "wdth" in axes else None
        _add_copy(copy_path, stretch)
        _sources[copy_path] = source
