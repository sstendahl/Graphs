// SPDX-License-Identifier: GPL-3.0-or-later
namespace Graphs {
    /**
     * Custom Canvas implementation.
     */
    public class Canvas : Gtk.DrawingArea {
        public Mode mode { get; set; default = Mode.PAN; }
        public Object figure { get; protected set; }

        public double min_selected { get; set; default = 0; }
        public double max_selected { get; set; default = 0; }

        public signal void edit_request (string id);
        public signal void view_changed ();
        public signal void legend_moved ();
    }
}
