// SPDX-License-Identifier: GPL-3.0-or-later
namespace Graphs {
    public enum DateOrder {
        YEAR_MONTH_DAY,
        DAY_MONTH_YEAR,
        MONTH_DAY_YEAR
    }

    namespace Units {
        public const string DATETIME = "datetime";

        public bool is_datetime (string unit) {
            return unit == DATETIME;
        }

        public bool compatible (string unit, string other) {
            return is_datetime (unit) == is_datetime (other);
        }

        public DateTime? to_datetime (double days) {
            return new DateTime.from_unix_utc (0).add ((TimeSpan) Math.round (days * TimeSpan.DAY));
        }

        public double from_unix_time (double seconds) throws ParseError {
            double days = seconds / 86400;
            if (to_datetime (days) == null) {
                throw new ParseError.INVALID (_("Could not read \"%s\" as UNIX time in seconds").printf (seconds.to_string ()));
            }
            return days;
        }

        public string format_datetime (double days) {
            DateTime? date_time = to_datetime (days);
            if (date_time == null) return MathTools.prettyprint_double (days);
            return date_time.format ("%Y-%m-%d %H:%M:%S");
        }
    }
}
