# SPDX-License-Identifier: GPL-3.0-or-later
"""graphs module init."""
import gettext
import logging
import pkgutil

import gi

gi.require_version("Graphs", "1")
gi.require_version("Pango", "1.0")
gi.require_version("PangoCairo", "1.0")
__path__ = pkgutil.extend_path(__path__, __name__)


def startup(debug: bool, localedir: str, gettext_package: str) -> None:
    """Handle Application setup."""
    from gi.repository import Graphs

    from graphs.canvas import scales
    from graphs.python_helper import PythonHelper
    from graphs.styles import StyleManager

    import matplotlib
    from matplotlib import font_manager

    logging.basicConfig(
        format="%(levelname)s: %(message)s",
        level=logging.DEBUG if debug else logging.INFO,
    )
    logging.getLogger("matplotlib.font_manager").disabled = True
    logging.debug("Begin Application startup")

    gettext.bindtextdomain(gettext_package, localedir)
    gettext.textdomain(gettext_package)

    matplotlib.use("Gtk4Cairo", force=True)

    _ = gettext.gettext
    for f in font_manager.findSystemFonts(fontpaths=None, fontext="ttf"):
        try:
            font_manager.fontManager.addfont(f)
        except RuntimeError:
            logging.warning(_("Could not load {font}").format(font=f))

    scales.register_scales()

    PythonHelper()
    StyleManager()

    parsers = [
        Graphs.ColumnsParser.new(),
        Graphs.ProjectParser.new(),
        Graphs.SqlParser.new(),
        Graphs.SpreadsheetParser.new(),
        Graphs.XrdmlParser.new(),
        Graphs.XryParser.new(),
    ]
    Graphs.DataImporter.new(parsers)
