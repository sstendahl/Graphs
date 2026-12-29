// SPDX-License-Identifier: GPL-3.0-or-later
namespace Graphs.CurveFitting {
    [GtkTemplate (ui = "/se/sjoerd/Graphs/ui/curve-fitting/parameters.ui")]
    private class ParameterBox : Adw.ExpanderRow {

        [GtkChild]
        public unowned Gtk.Button copy_button { get; }
        [GtkChild]
        public unowned Adw.EntryRow initial { get; }
        [GtkChild]
        public unowned Adw.EntryRow upper_bound { get; }
        [GtkChild]
        public unowned Adw.EntryRow lower_bound { get; }

        public FittingParameter param { get; construct set; }

        public signal void copied ();

        public ParameterBox (FittingParameter param) {
            this.param = param;
            this.title = param.get_name ();
            initial.set_text (param.get_initial ().to_string ());
            lower_bound.set_text (param.get_lower_bound ().to_string ());
            upper_bound.set_text (param.get_upper_bound ().to_string ());
        }

        public void set_bounds_visible (bool visible) {
            upper_bound.set_visible (visible);
            lower_bound.set_visible (visible);
        }

        [GtkCallback]
        private void on_copy () {
            get_clipboard ().set_text (subtitle);
            copied ();
        }
    }
}
