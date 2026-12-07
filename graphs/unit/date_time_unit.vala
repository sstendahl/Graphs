// SPDX-License-Identifier: GPL-3.0-or-later
namespace Graphs {
    public enum DateFormat {
        YEAR_MONTH_DAY,
        DAY_MONTH_YEAR,
        MONTH_DAY_YEAR,
        UNIX;

        public unowned string friendly_string () {
            EnumClass enumc = (EnumClass) typeof (DateFormat).class_ref ();
            unowned EnumValue? eval = enumc.get_value (this);
            return eval.value_nick;
        }

        public static DateFormat parse (string date_format) {
            EnumClass enumc = (EnumClass) typeof (DateFormat).class_ref ();
            unowned EnumValue? eval = enumc.get_value_by_nick (date_format);
            return (DateFormat) eval.value;
        }
    }

    public class DateTimeUnit : Unit {
        public const string NAME = "datetime";

        public DateTimeUnit () {
            Object (name: NAME);
        }

        public static DateTime? to_datetime (double days) {
            // DateTime doesnt support years outside of 1 to 9999
            if (days.is_nan () || days < -719162 || days >= 2932897) return null;
            return new DateTime.from_unix_utc (0).add ((TimeSpan) Math.round (days * TimeSpan.DAY));
        }

        public static double from_unix_time (double seconds) throws ParseError {
            double days = seconds / 86400;
            if (to_datetime (days) == null) {
                throw new ParseError.INVALID (_("Could not read \"%s\" as UNIX time in seconds").printf (seconds.to_string ()));
            }
            return days;
        }

        public override string format (double days) {
            DateTime? date_time = to_datetime (days);
            if (date_time == null) return base.format (days);
            return date_time.format ("%Y-%m-%d %H:%M:%S");
        }

        public override bool try_parse (string text, out double days) {
            return PythonHelper.try_parse_date (text, DateFormat.YEAR_MONTH_DAY, out days);
        }
    }
}
