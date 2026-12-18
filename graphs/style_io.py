# SPDX-License-Identifier: GPL-3.0-or-later
"""
Module for parsing and writing styles.

This module is intended to be used at build time and thus must not depend on
other graphs modules.
"""
import contextlib
import logging
import typing
from gettext import gettext as _

from cycler import cycler

from gi.repository import Gio

from matplotlib import RcParams, cbook, rcParamsDefault, rc_context
from matplotlib.figure import Figure
from matplotlib.font_manager import (
    FontProperties,
    font_scalings,
    stretch_dict,
    weight_dict,
)
from matplotlib.style.core import STYLE_BLACKLIST

import numpy

STYLE_IGNORELIST = [
    "savefig.dpi",
    "savefig.facecolor",
    "savefig.edgecolor",
    "savefig.format",
    "savefig.bbox",
    "savefig.pad_inches",
    "savefig.transparent",
    "savefig.orientation",
]
LINESTYLE_NAMES = {
    "-": "solid",
    ":": "dotted",
    "--": "dashed",
    "-.": "dashdot",
}
FONT_SIZE_KEYS = [
    "font.size",
    "axes.labelsize",
    "xtick.labelsize",
    "ytick.labelsize",
    "legend.fontsize",
    "figure.labelsize",
    "figure.titlesize",
    "axes.titlesize",
]

FONT_PARAMS = {
    "titlefont": ("axes.titlesize", "axes.titleweight"),
    "labelfont": ("axes.labelsize", "axes.labelweight"),
    "ticklabelfont": ("xtick.labelsize", "font.weight"),
    "legendfont": ("legend.fontsize", "font.weight"),
}
FONT_FAMILY_ALIASES = {
    "sans": "sans-serif",
    "sans serif": "sans-serif",
}
GENERIC_FONT_FAMILIES = [
    "serif",
    "sans-serif",
    "cursive",
    "fantasy",
    "monospace",
]

STYLE_CUSTOM_PARAMS = [
    "name",
    "ticklabels",
    "plottype",
    "stepposition",
    "barwidth",
    "baralign",
    "edgewidth",
    "edgecolor",
    "errorbar.capsize",
    "errorbar.capthick",
    "errorbar.linewidth",
    "errorbar.barsabove",
    "errorbar.color_cycle",
    *FONT_PARAMS,
]


class StyleParseError(Exception):
    """Custom Error for when a style cannot be parsed."""


def _get_param(style: RcParams, key: str):
    """Get a parameter of a style, or matplotlib's default for it."""
    return style[key] if key in style else rcParamsDefault[key]


def _get_font_family(style: RcParams) -> str:
    """Get the font family that matplotlib uses first for a style."""
    families = _get_param(style, "font.family") or ["sans-serif"]
    family = FONT_FAMILY_ALIASES.get(families[0], families[0])
    if family in GENERIC_FONT_FAMILIES:
        return (_get_param(style, f"font.{family}") or [family])[0]
    return family


def _get_font_size(style: RcParams, key: str) -> float:
    """Get a font size of a style in points."""
    size = _get_param(style, key)
    if isinstance(size, str):
        return font_scalings[size] * _get_param(style, "font.size")
    return float(size)


def _get_default_font(style: RcParams, font_param: str) -> FontProperties:
    """Get the font matplotlib uses for a style."""
    size_key, weight_key = FONT_PARAMS[font_param]
    font = FontProperties(
        family=_get_font_family(style),
        style="normal",
        variant="normal",
        weight="normal",
        stretch="normal",
        size=_get_font_size(style, size_key),
    )
    for setter, key in (
        (font.set_style, "font.style"),
        (font.set_variant, "font.variant"),
        (font.set_weight, weight_key),
        (font.set_stretch, "font.stretch"),
    ):
        with contextlib.suppress(ValueError):
            setter(_get_param(style, key))
    return font


def _parse_font(
    style: RcParams,
    graphs_params: dict,
    key: str,
    filename: str,
) -> str:
    """Get a font of a style, completed with matplotlib's default."""
    font = _get_default_font(style, key)
    pattern = graphs_params.get(key)
    if pattern is not None:
        try:
            font.set_fontconfig_pattern(pattern)
        except (AttributeError, KeyError, TypeError, ValueError):
            msg = _("Bad value in file {file}, invalid font {key}")
            logging.warning(msg.format(file=filename, key=key))
            font = _get_default_font(style, key)
    font.set_weight(weight_dict.get(font.get_weight(), font.get_weight()))
    font.set_stretch(stretch_dict.get(font.get_stretch(), font.get_stretch()))
    return font.get_fontconfig_pattern()


def update_font_params(style: RcParams, graphs_params: dict) -> None:
    """Set the font parameters of a style, based on its fonts."""
    title_font = FontProperties(graphs_params["titlefont"])
    label_font = FontProperties(graphs_params["labelfont"])
    tick_font = FontProperties(graphs_params["ticklabelfont"])
    legend_font = FontProperties(graphs_params["legendfont"])

    family = tick_font.get_family()[0]
    style["font.family"] = ["sans-serif"]
    style["font.sans-serif"] = [family] + [
        fallback for fallback in _get_param(style, "font.sans-serif")
        if fallback != family
    ]
    style["font.style"] = tick_font.get_style()
    style["font.variant"] = tick_font.get_variant()
    style["font.weight"] = tick_font.get_weight()
    style["font.stretch"] = tick_font.get_stretch()
    style["font.size"] = tick_font.get_size()
    style["xtick.labelsize"] = tick_font.get_size()
    style["ytick.labelsize"] = tick_font.get_size()
    for key in ("axes.title", "figure.title"):
        style[key + "size"] = title_font.get_size()
        style[key + "weight"] = title_font.get_weight()
    for key in ("axes.label", "figure.label"):
        style[key + "size"] = label_font.get_size()
        style[key + "weight"] = label_font.get_weight()
    style["legend.fontsize"] = legend_font.get_size()


def parse(
    file: Gio.File,
    validate: tuple[RcParams, dict] = None,
) -> (RcParams, dict):
    """
    Parse a style to RcParams.

    This is an improved version of matplotlibs '_rc_params_in_file()' function.
    It is also modified to work with GFile instead of the python builtin
    functions.
    """

    def _apply_defaults(
        target_dict: dict | RcParams,
        defaults: dict,
        filename,
    ) -> None:
        for key, value in defaults.items():
            if key not in target_dict:
                msg = (
                    "Parameter {key} not found in {filename}, using"
                    " default value: {value}"
                )
                msg = msg.format(key=key, filename=filename, value=value)
                logging.debug(msg)
                target_dict[key] = value

    style = RcParams()
    graphs_params = {"name": None}
    named_font_sizes = {}
    filename = file.get_basename()
    try:
        stream = Gio.DataInputStream.new(file.read(None))
        for line_number, line in enumerate(stream, 1):
            if line[:9] == "#~graphs ":
                graphs_param = True
                line = line[9:]
            else:
                graphs_param = False
            # legacy support for names at second line
            if line_number == 2 and graphs_params["name"] is None \
                    and line[:2] == "# ":
                graphs_params["name"] = line[2:]
            line = cbook._strip_comment(line)
            if not line:
                continue
            try:
                key, value = line.split(":", 1)
            except ValueError:
                msg = _("Missing colon in file {file}, line {line}")
                logging.warning(msg.format(file=filename, line=line_number))
                continue
            key = key.strip()
            value = value.strip()
            if value.startswith('"') and value.endswith('"'):
                value = value[1:-1]  # strip double quotes
            if key in STYLE_BLACKLIST:
                msg = _("Non-style related parameter {param} in file {file}")
                logging.warning(msg.format(param=key, file=filename))
            elif key in STYLE_IGNORELIST:
                msg = _("Ignoring parameter {param} in file {file}")
                logging.warning(msg.format(param=key, file=filename))
            elif key != "name" and (
                key in (graphs_params if graphs_param else style)
                or not graphs_param and key in named_font_sizes
            ):
                msg = _("Duplicate key in file {file}, on line {line}")
                logging.warning(msg.format(file=filename, line=line_number))
            else:
                if key in FONT_SIZE_KEYS \
                        and not value.replace(".", "", 1).isdigit():
                    if value in font_scalings:
                        named_font_sizes[key] = font_scalings[value]
                    else:
                        msg = _("Bad value in file {file} on line {line}")
                        logging.warning(
                            msg.format(file=filename, line=line_number),
                        )
                    continue
                elif key == "font.weight" and not value.isdigit():
                    try:
                        value = weight_dict[value]
                    except KeyError:
                        continue
                elif key == "grid.linestyle":
                    value = LINESTYLE_NAMES.get(value, value)
                    if value not in LINESTYLE_NAMES.values():
                        value = "solid"
                try:
                    if graphs_param:
                        if key not in STYLE_CUSTOM_PARAMS:
                            msg = _(
                                "Bad value in file {file} on line {line},"
                                " custom parameter {key} is not supported",
                            )
                            logging.warning(
                                msg.format(
                                    file=filename,
                                    line=line_number,
                                    key=key,
                                ),
                            )
                            continue
                        if key in FONT_PARAMS:
                            # A font pattern, read after the file
                            graphs_params[key] = value
                            continue
                        # Convert boolean-strings to boolean:
                        bool_mapping = {"false": False, "true": True}
                        value = bool_mapping.get(value.lower(), value)
                        if key == "errorbar.color_cycle":
                            color = ["#" + c.strip() for c in value.split(",")]
                            value = cycler(color=color)
                        elif key == "edgecolor":
                            value = "#" + value
                        else:
                            with contextlib.suppress(ValueError):
                                value = float(value)
                        graphs_params[key] = value
                    else:
                        style[key] = value
                except (KeyError, ValueError):
                    msg = _("Bad value in file {file} on line {line}")
                    logging.warning(
                        msg.format(file=filename, line=line_number),
                    )
    except UnicodeDecodeError as error:
        msg = _("Could not parse {filename}").format(filename=filename)
        raise StyleParseError(msg) from error
    finally:
        stream.close()

    # Named font sizes are relative to font.size
    if "font.size" in named_font_sizes:
        style["font.size"] = named_font_sizes.pop("font.size") \
            * rcParamsDefault["font.size"]
    if "font.size" in style:
        font_size = style["font.size"]
    elif validate is not None:
        font_size = validate[0]["font.size"]
    else:
        font_size = rcParamsDefault["font.size"]
    for key, scaling in named_font_sizes.items():
        style[key] = round(scaling * font_size, 2)

    if validate is not None:
        style_defaults, graph_defaults = validate
        _apply_defaults(style, style_defaults, filename)

    for key in FONT_PARAMS:
        graphs_params[key] = _parse_font(style, graphs_params, key, filename)
    update_font_params(style, graphs_params)

    if validate is not None:
        _apply_defaults(graphs_params, graph_defaults, filename)

    if graphs_params["name"] is None:
        msg = _("File {file}, does not contain name tag")
        logging.warning(msg.format(file=filename))
        graphs_params["name"] = filename
    return style, graphs_params


WRITE_IGNORELIST = STYLE_IGNORELIST + [
    "lines.dashdot_pattern",
    "lines.dashed_pattern",
    "lines.dotted_pattern",
    "lines.dash_capstyle",
    "lines.dash_joinstyle",
    "lines.solid_capstyle",
    "lines.solid_joinstyle",
]


def write(file: Gio.File, style: RcParams, graphs_params: dict) -> None:
    """Write a style to a file."""
    stream = Gio.DataOutputStream.new(file.replace(None, False, 0, None))
    stream.put_string("# Generated via Graphs\n")
    for key, value in graphs_params.items():
        if key == "errorbar.color_cycle":
            value = ", ".join(c.lstrip("#") for c in value.by_key()["color"])
        elif key == "edgecolor":
            value = value.lstrip("#")
        stream.put_string(f"#~graphs {key}: {value}\n")
    for key, value in style.items():
        if key not in STYLE_BLACKLIST and key not in WRITE_IGNORELIST:
            value = str(value).replace("#", "")
            if key != "axes.prop_cycle":
                value = value.replace("[", "").replace("]", "")
                value = value.replace("'", "").replace("'", "")
                value = value.replace('"', "").replace('"', "")
            stream.put_string(f"{key}: {value}\n")
    stream.close()


_PREVIEW_XDATA = numpy.linspace(0, 10, 30)
_PREVIEW_YDATA1 = numpy.sin(_PREVIEW_XDATA)
_PREVIEW_YDATA2 = numpy.cos(_PREVIEW_XDATA)


def _plot_preview(axis, graphs_params: dict) -> None:
    """Plot the preview data with the plot type of the style."""
    plottype = graphs_params["plottype"]
    if plottype == "line":
        axis.plot(_PREVIEW_XDATA, _PREVIEW_YDATA1)
        axis.plot(_PREVIEW_XDATA, _PREVIEW_YDATA2)
        return

    xdata = numpy.linspace(0, 10, 10 if plottype == "bars" else 16)
    for ydata in (numpy.sin(xdata), numpy.cos(xdata)):
        if plottype == "stairs":
            position = graphs_params["stepposition"]
            axis.plot(xdata, ydata, drawstyle=f"steps-{position}")
        elif plottype == "bars":
            axis.bar(
                xdata,
                ydata,
                graphs_params["barwidth"] * (xdata[1] - xdata[0]),
            )
        elif plottype == "stems":
            gaps = numpy.full_like(ydata, numpy.nan)
            axis.plot(
                numpy.column_stack((xdata, xdata, gaps)).ravel(),
                numpy.column_stack((ydata * 0, ydata, gaps)).ravel(),
                markevery=(1, 3),
            )


def create_preview(
    file: typing.IO,
    params: tuple[RcParams, dict],
    file_format: str = "svg",
    dpi: int = 100,
) -> None:
    """Create preview of params and write it to file."""
    style_params, graphs_params = params
    with rc_context(style_params):
        # set render size in inch
        figure = Figure(figsize=(5, 3))
        axis = figure.add_subplot()
        axis.spines.bottom.set_visible(True)
        axis.spines.left.set_visible(True)
        if style_params["axes.spines.top"] and graphs_params["ticklabels"]:
            tick_params = {
                "labelleft": style_params["ytick.left"],
                "labelright": style_params["ytick.right"],
                "labeltop": style_params["xtick.top"],
                "labelbottom": style_params["xtick.bottom"],
            }
            axis.tick_params(which="both", **tick_params)
        else:
            axis.tick_params(which="both", top=False, right=False)
        _plot_preview(axis, graphs_params)
        label_font = FontProperties(graphs_params["labelfont"])
        axis.set_xlabel(_("X Label"), fontproperties=label_font)
        axis.set_ylabel(_("Y Label"), fontproperties=label_font)
        figure.savefig(file, format=file_format, dpi=dpi)
