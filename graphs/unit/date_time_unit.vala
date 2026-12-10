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

        private static Once<DateTimeUnit> _default;

        public DateTimeUnit () {
            Object (name: NAME);
        }

        public static new unowned DateTimeUnit get_default () {
            return _default.once (() => { return new DateTimeUnit (); });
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
            return parse_date (text, DateFormat.YEAR_MONTH_DAY, out days);
        }

        public static bool parse_date (string text, DateFormat date_format, out double days) {
            days = double.NAN;
            string str = text.strip ();
            DateTime? date_time = new DateTime.from_iso8601 (str, new TimeZone.utc ());
            if (date_time == null) date_time = parse_fallback (str.down (), date_format);
            if (date_time == null) return false;
            days = date_time.difference (new DateTime.from_unix_utc (0)) / (double) TimeSpan.DAY;
            return true;
        }

        public static bool looks_like_date (string text) {
            double days;
            return parse_date (text, DateFormat.DAY_MONTH_YEAR, out days)
                || parse_date (text, DateFormat.MONTH_DAY_YEAR, out days);
        }

        private static DateTime? parse_fallback (string text, DateFormat date_format) {
            string spaced = text
                .replace ("utc", "z").replace ("gmt", "z").replace ("t", " ")
                .replace ("am", " am").replace ("pm", " pm").replace ("z", " z").replace ("+", " +");

            string date = "", time = "", am_pm = "";
            var zone = new TimeZone.utc ();
            foreach (string word in spaced.split (" ")) {
                if (word == "" || word == "z") continue;

                if (word == "am" || word == "pm") {
                    if (am_pm != "") return null;
                    am_pm = word;
                } else if (word[0] == '+' || word[0] == '-') {
                    try {
                        zone = new TimeZone.identifier (word);
                    } catch (Error e) {
                        return null;
                    }
                } else if (":" in word) {
                    if (time != "") return null;
                    time = word;
                } else {
                    if (date != "") return null;
                    date = word;
                }
            }
            if (date == "" && time == "") return null;

            int year = 1970, month = 1, day = 1, hour = 0, minute = 0;
            double second = 0;
            if (date != "" && !read_date (date, date_format, out year, out month, out day)) return null;
            if (time != "" && !read_time (time, out hour, out minute, out second)) return null;

            if (am_pm != "") {
                if (time == "" || hour < 1 || hour > 12) return null;
                if (hour == 12) hour = 0;
                if (am_pm == "pm") hour += 12;
            }
            return new DateTime (zone, year, month, day, hour, minute, second);
        }

        private static bool read_date (string text, DateFormat date_format, out int year, out int month, out int day) {
            year = month = day = 0;
            string[] fields = text.split_set ("-/.");
            if (fields.length != 3 || !is_number (fields[0]) || !is_number (fields[1]) || !is_number (fields[2])) {
                return false;
            }

            if (fields[0].length == 4) {
                year = int.parse (fields[0]);
                month = int.parse (fields[1]);
                day = int.parse (fields[2]);
            } else if (fields[2].length == 4 || fields[2].length == 2) {
                bool day_first = date_format == DateFormat.DAY_MONTH_YEAR;
                year = int.parse (fields[2]);
                if (fields[2].length == 2) year += year < 69 ? 2000 : 1900;
                month = int.parse (fields[day_first ? 1 : 0]);
                day = int.parse (fields[day_first ? 0 : 1]);
            } else {
                return false;
            }
            return true;
        }

        private static bool read_time (string text, out int hour, out int minute, out double second) {
            hour = minute = 0;
            second = 0;
            string[] fields = text.split (":");
            if (fields.length != 2 && fields.length != 3) return false;
            if (!is_number (fields[0]) || !is_number (fields[1])) return false;

            hour = int.parse (fields[0]);
            minute = int.parse (fields[1]);
            return fields.length == 2 || double.try_parse (fields[2], out second);
        }

        private static bool is_number (string text) {
            if (text == "") return false;
            for (int i = 0; i < text.length; i++) {
                if (!text[i].isdigit ()) return false;
            }
            return true;
        }
    }
}
