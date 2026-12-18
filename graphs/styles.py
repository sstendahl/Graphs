# SPDX-License-Identifier: GPL-3.0-or-later
"""Module for style utilities."""
import io

from cycler import cycler

from gi.repository import GLib, Gdk, Gio, Graphs, Pango

from graphs import style_io

from matplotlib import RcParams
from matplotlib.font_manager import FontProperties, stretch_dict, weight_dict


def _font_to_pango(pattern: str) -> Pango.FontDescription:
    """Convert a matplotlib font pattern to a Pango font description."""
    font = FontProperties(pattern)
    description = Pango.FontDescription.new()
    description.set_family(font.get_family()[0])
    description.set_style(getattr(Pango.Style, font.get_style().upper()))

    # Round to a weight that exists as Pango name
    weight = weight_dict.get(font.get_weight(), font.get_weight())
    weight = round(int(weight), -2)
    description.set_weight(Pango.Weight(max(weight, 100)))

    # matplotlib's stretches go from 100 to 900, Pango's from 0 to 8
    stretch = stretch_dict.get(font.get_stretch(), font.get_stretch())
    stretch = round(int(stretch) / 100) - 1
    description.set_stretch(Pango.Stretch(min(max(stretch, 0), 8)))

    description.set_size(round(font.get_size() * Pango.SCALE))
    return description


def _font_from_pango(description: Pango.FontDescription) -> str:
    """Convert a Pango font description to a matplotlib font pattern."""
    return FontProperties(
        family=description.get_family(),
        style=description.get_style().value_nick,
        variant="normal",
        weight=int(description.get_weight()),
        stretch=description.get_stretch().value_nick,
        size=round(description.get_size() / Pango.SCALE, 2),
    ).get_fontconfig_pattern()


class StyleParameters(Graphs.StyleParameters):
    """Custom Style Parameters class."""

    def __init__(self, params: tuple[RcParams, dict]):
        super().__init__(name=params[1]["name"])
        data = self.props.data

        data.set_title_font(_font_to_pango(params[1]["titlefont"]))
        data.set_label_font(_font_to_pango(params[1]["labelfont"]))
        data.set_tick_label_font(_font_to_pango(params[1]["ticklabelfont"]))
        data.set_legend_font(_font_to_pango(params[1]["legendfont"]))

        data.linestyle = \
            Graphs.data_linestyle_from_style(params[0]["lines.linestyle"])
        data.linewidth = params[0]["lines.linewidth"]
        data.markerstyle = \
            Graphs.data_markerstyle_from_style(params[0]["lines.marker"])
        data.markersize = params[0]["lines.markersize"]
        data.plottype = Graphs.data_plot_type_from_style(params[1]["plottype"])
        data.stepposition = \
            Graphs.data_step_position_from_style(params[1]["stepposition"])
        data.barwidth = params[1]["barwidth"]
        data.baralign = Graphs.data_bar_align_from_style(params[1]["baralign"])
        data.edgewidth = params[1]["edgewidth"]
        data.edgecolor = params[1]["edgecolor"]

        data.errorbar_capsize = params[1]["errorbar.capsize"]
        data.errorbar_capthick = params[1]["errorbar.capthick"]
        data.errorbar_linewidth = params[1]["errorbar.linewidth"]
        data.errorbar_barsabove = params[1]["errorbar.barsabove"]

        data.axis_width = params[0]["axes.linewidth"]
        data.draw_frame = params[0]["axes.spines.bottom"]
        data.tick_direction = \
            Graphs.tick_direction_from_string(params[0]["xtick.direction"])
        data.minor_ticks = params[0]["xtick.minor.visible"]
        data.major_tick_width = params[0]["xtick.major.width"]
        data.minor_tick_width = params[0]["xtick.minor.width"]
        data.major_tick_length = params[0]["xtick.major.size"]
        data.minor_tick_length = params[0]["xtick.minor.size"]
        data.tick_bottom = params[0]["xtick.bottom"]
        data.tick_left = params[0]["ytick.left"]
        data.tick_top = params[0]["xtick.top"]
        data.tick_right = params[0]["ytick.right"]
        data.tick_labels = params[1]["ticklabels"]

        data.show_grid = params[0]["axes.grid"]
        data.grid_axis = \
            Graphs.grid_axis_from_style(params[0]["axes.grid.axis"])
        data.grid_linestyle = \
            Graphs.equation_linestyle_from_style(params[0]["grid.linestyle"])
        data.grid_linewidth = params[0]["grid.linewidth"]
        data.grid_opacity = params[0]["grid.alpha"]

        data.value_padding = params[0]["xtick.major.pad"]
        data.label_padding = params[0]["axes.labelpad"]
        data.title_padding = params[0]["axes.titlepad"]

        data.text_color = params[0]["text.color"]
        data.tick_color = params[0]["xtick.color"]
        data.axis_color = params[0]["axes.edgecolor"]
        data.grid_color = params[0]["grid.color"]
        data.background_color = params[0]["axes.facecolor"]
        data.outline_color = params[0]["figure.facecolor"]

        data.set_color_cycle(params[0]["axes.prop_cycle"].by_key()["color"])
        data.set_errorbar_cycle(
            params[1]["errorbar.color_cycle"].by_key()["color"],
        )

        self.style_params = params[0]
        self.graphs_params = params[1]

    def update(self) -> None:
        """Update style parameters."""
        self.graphs_params["name"] = self.props.name
        data = self.props.data

        for key, font in (
            ("titlefont", data.title_font),
            ("labelfont", data.label_font),
            ("ticklabelfont", data.tick_label_font),
            ("legendfont", data.legend_font),
        ):
            self.graphs_params[key] = _font_from_pango(font)
        style_io.update_font_params(self.style_params, self.graphs_params)

        self.style_params["lines.linestyle"] = \
            Graphs.python_data_linestyle_to_style(data.linestyle)
        self.style_params["lines.linewidth"] = data.linewidth
        self.style_params["lines.marker"] = \
            Graphs.python_data_markerstyle_to_style(data.markerstyle)
        self.style_params["lines.markersize"] = data.markersize
        self.graphs_params["plottype"] = \
            Graphs.python_data_plot_type_to_style(data.plottype)
        self.graphs_params["stepposition"] = \
            Graphs.python_data_step_position_to_style(data.stepposition)
        self.graphs_params["barwidth"] = data.barwidth
        self.graphs_params["baralign"] = \
            Graphs.python_data_bar_align_to_style(data.baralign)
        self.graphs_params["edgewidth"] = data.edgewidth
        self.graphs_params["edgecolor"] = data.edgecolor

        self.graphs_params["errorbar.capsize"] = data.errorbar_capsize
        self.graphs_params["errorbar.capthick"] = data.errorbar_capthick
        self.graphs_params["errorbar.linewidth"] = data.errorbar_linewidth
        self.graphs_params["errorbar.barsabove"] = data.errorbar_barsabove

        for key in (
            "axes.spines.bottom",
            "axes.spines.left",
            "axes.spines.top",
            "axes.spines.right",
        ):
            self.style_params[key] = data.draw_frame

        tick_direction = Graphs.tick_direction_to_string(data.tick_direction)
        self.style_params["xtick.direction"] = tick_direction
        self.style_params["ytick.direction"] = tick_direction
        self.style_params["xtick.minor.visible"] = data.minor_ticks
        self.style_params["ytick.minor.visible"] = data.minor_ticks
        self.style_params["xtick.major.width"] = data.major_tick_width
        self.style_params["ytick.major.width"] = data.major_tick_width
        self.style_params["xtick.minor.width"] = data.minor_tick_width
        self.style_params["ytick.minor.width"] = data.minor_tick_width
        self.style_params["xtick.major.size"] = data.major_tick_length
        self.style_params["ytick.major.size"] = data.major_tick_length
        self.style_params["xtick.minor.size"] = data.minor_tick_length
        self.style_params["ytick.minor.size"] = data.minor_tick_length
        self.style_params["xtick.bottom"] = data.tick_bottom
        self.style_params["ytick.left"] = data.tick_left
        self.style_params["xtick.top"] = data.tick_top
        self.style_params["ytick.right"] = data.tick_right
        self.graphs_params["ticklabels"] = data.tick_labels

        self.style_params["axes.grid"] = data.show_grid
        self.style_params["axes.grid.axis"] = \
            Graphs.python_grid_axis_to_style(data.grid_axis)
        self.style_params["grid.linestyle"] = \
            Graphs.python_equation_linestyle_to_style(data.grid_linestyle)
        self.style_params["axes.linewidth"] = data.axis_width
        self.style_params["grid.linewidth"] = data.grid_linewidth
        self.style_params["grid.alpha"] = data.grid_opacity

        for key in (
            "xtick.major.pad",
            "ytick.major.pad",
            "xtick.minor.pad",
            "ytick.minor.pad",
        ):
            self.style_params[key] = data.value_padding
        self.style_params["axes.labelpad"] = data.label_padding
        self.style_params["axes.titlepad"] = data.title_padding

        self.style_params["xtick.color"] = data.tick_color
        self.style_params["ytick.color"] = data.tick_color
        self.style_params["axes.edgecolor"] = data.axis_color
        self.style_params["grid.color"] = data.grid_color
        self.style_params["axes.facecolor"] = data.background_color
        self.style_params["figure.facecolor"] = data.outline_color
        self.style_params["figure.edgecolor"] = data.outline_color
        for key in (
            "text.color",
            "axes.labelcolor",
            "xtick.labelcolor",
            "ytick.labelcolor",
        ):
            self.style_params[key] = data.text_color

        line_colors = data.color_cycle
        self.style_params["axes.prop_cycle"] = cycler(color=line_colors)
        self.style_params["patch.facecolor"] = line_colors[0]

        err_colors = data.errorbar_cycle
        self.graphs_params["errorbar.color_cycle"] = cycler(color=err_colors)

    def as_tuple(self) -> tuple[RcParams, dict]:
        """Return params as tuple."""
        return self.style_params, self.graphs_params


class StyleManager(Graphs.StyleManager):
    """
    Main Style Manager.

    Keeps track of all files in the style dir and represents them in
    the `selection_model` property.
    """

    __gtype_name__ = "GraphsPythonStyleManager"

    def __init__(self):
        super().__init__()
        self.connect("params-request", self._on_params_request)
        self.connect("preview-request", self._on_preview_request)
        self.connect("create-style-request", self._on_create_style_request)
        self.connect("save-request", self._on_save_request)

        self.setup()

    @staticmethod
    def _on_params_request(
        self,
        file: Gio.File,
        validate: Graphs.StyleParameters,
    ) -> Graphs.StyleParameters:
        validate = None if validate is None else validate.as_tuple()
        return StyleParameters(style_io.parse(file, validate))

    @staticmethod
    def _on_save_request(
        self,
        file: Gio.File,
        style: Graphs.StyleParameters,
    ) -> None:
        style_io.write(file, style.style_params, style.graphs_params)

    @staticmethod
    def _on_preview_request(
        self,
        params: Graphs.StyleParameters,
    ) -> Gdk.Texture:
        buffer = io.BytesIO()
        style_io.create_preview(buffer, params.as_tuple(), "png", 31)
        return Gdk.Texture.new_from_bytes(GLib.Bytes.new(buffer.getvalue()))

    @staticmethod
    def _on_create_style_request(
        self,
        template: Graphs.Style,
        destination: Gio.File,
        new_name: str,
    ) -> None:
        """Copy a style."""
        style_params, graphs_params = style_io.parse(
            template.get_file(),
            self.get_system_style_params().as_tuple(),
        )
        graphs_params["name"] = new_name
        style_io.write(destination, style_params, graphs_params)
