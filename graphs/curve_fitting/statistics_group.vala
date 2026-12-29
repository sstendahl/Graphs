// SPDX-License-Identifier: GPL-3.0-or-later
namespace Graphs.CurveFitting {
    [GtkTemplate (ui = "/se/sjoerd/Graphs/ui/curve-fitting/statistics.ui")]
    private class StatisticsGroup : Adw.PreferencesGroup {

        [GtkChild]
        private unowned Adw.ActionRow r2_row { get; }
        [GtkChild]
        private unowned Adw.ActionRow adjusted_r2_row { get; }
        [GtkChild]
        private unowned Adw.ActionRow rmse_row { get; }
        [GtkChild]
        private unowned Adw.ActionRow sse_row { get; }

        public void clear () {
            r2_row.subtitle = "—";
            adjusted_r2_row.subtitle = "—";
            rmse_row.subtitle = "—";
            sse_row.subtitle = "—";
        }

        public void set_statistics (FitMetrics metrics, bool round) {
            r2_row.subtitle = format_number (metrics.r2, round);
            adjusted_r2_row.subtitle = format_number (metrics.adjusted_r2, round);
            rmse_row.subtitle = format_number (metrics.rmse, round);
            sse_row.subtitle = format_number (metrics.sse, round);
        }
    }
}
