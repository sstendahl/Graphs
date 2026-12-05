// SPDX-License-Identifier: GPL-3.0-or-later
namespace Graphs {
    private enum ColumnsDelimiter {
        WHITESPACE,
        TAB,
        COLON,
        SEMICOLON,
        COMMA,
        PERIOD,
        CUSTOM;

        public unowned string friendly_string () {
            EnumClass enumc = (EnumClass) typeof (ColumnsDelimiter).class_ref ();
            unowned EnumValue? eval = enumc.get_value (this);
            return eval.value_nick;
        }

        public static ColumnsDelimiter parse (string delimiter) {
            EnumClass enumc = (EnumClass) typeof (ColumnsDelimiter).class_ref ();
            unowned EnumValue? eval = enumc.get_value_by_nick (delimiter);
            return (ColumnsDelimiter) eval.value;
        }

        public unowned string to_regex_pattern (string custom_delimiter) throws ParseError {
            switch (this) {
                case WHITESPACE: return "\\s+";
                case TAB: return "\\t";
                case COLON: return ":";
                case SEMICOLON: return ";";
                case COMMA: return ",";
                case PERIOD: return "\\.";
                case CUSTOM:
                    if (custom_delimiter.length == 0) {
                        throw new ParseError.INVALID_CONFIGURATION (
                            _("Custom delimiter cannot be empty")
                        );
                    }
                    return custom_delimiter;
                default: assert_not_reached ();
            }
        }
    }

    private enum ColumnsSeparator {
        COMMA,
        PERIOD;

        public unowned string friendly_string () {
            EnumClass enumc = (EnumClass) typeof (ColumnsSeparator).class_ref ();
            unowned EnumValue? eval = enumc.get_value (this);
            return eval.value_nick;
        }

        public unichar as_unichar () {
            return this == ColumnsSeparator.COMMA ? ',' : '.';
        }

        public static ColumnsSeparator parse (string separator) {
            EnumClass enumc = (EnumClass) typeof (ColumnsSeparator).class_ref ();
            unowned EnumValue? eval = enumc.get_value_by_nick (separator);
            return (ColumnsSeparator) eval.value;
        }
    }

    private enum ColumnsDateFormat {
        YEAR_MONTH_DAY,
        DAY_MONTH_YEAR,
        MONTH_DAY_YEAR,
        UNIX;

        public unowned string friendly_string () {
            EnumClass enumc = (EnumClass) typeof (ColumnsDateFormat).class_ref ();
            unowned EnumValue? eval = enumc.get_value (this);
            return eval.value_nick;
        }

        public DateOrder get_date_order () {
            switch (this) {
                case DAY_MONTH_YEAR: return DateOrder.DAY_MONTH_YEAR;
                case MONTH_DAY_YEAR: return DateOrder.MONTH_DAY_YEAR;
                default: return DateOrder.YEAR_MONTH_DAY;
            }
        }

        public static ColumnsDateFormat parse (string date_format) {
            EnumClass enumc = (EnumClass) typeof (ColumnsDateFormat).class_ref ();
            unowned EnumValue? eval = enumc.get_value_by_nick (date_format);
            return (ColumnsDateFormat) eval.value;
        }
    }

    private struct ColumnsItemSettings {
        public int column_x;
        public int column_y;
        public int xerr_index;
        public int yerr_index;
        public bool single_column;
        public bool use_xerr;
        public bool use_yerr;
        public string equation;

        public void load_from_variant (Variant variant) {
            variant.get ("(iiiibbbs)",
                out column_x,
                out column_y,
                out xerr_index,
                out yerr_index,
                out single_column,
                out use_xerr,
                out use_yerr,
                out equation
            );
        }

        public Variant to_variant () {
            return new Variant ("(iiiibbbs)",
                column_x,
                column_y,
                xerr_index,
                yerr_index,
                single_column,
                use_xerr,
                use_yerr,
                equation
            );
        }
    }

    public class ColumnsParser : Parser {
        public ColumnsParser () {
            Object (
                name: "columns",
                ui_name: C_("import-mode", "Columns"),
                filetype_name: null,
                file_suffixes: null
            );
        }

        public override void append_settings_widgets (ImportSettings settings, Gtk.Box settings_box) throws ParseError {
            settings_box.append (new ColumnsBox (settings));
        }

        public override ItemList parse (ImportSettings settings, StyleParameters style) throws ParseError {
            var reader = new ColumnsReader (settings);
            reader.parse ();
            return reader.add_items (style);
        }
    }
}
