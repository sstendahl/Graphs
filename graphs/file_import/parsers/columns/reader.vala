// SPDX-License-Identifier: GPL-3.0-or-later
namespace Graphs {
    [Compact]
    private class Column {
        public double[] data = new double[64];
        public string header = "";
        public uint requests = 0;
        public bool datetime = false;

        public double[] get_data () {
            if (requests == 0) assert_not_reached ();
            // If this is the last time the data is needed, transfer ownership
            if (requests-- == 1) return (owned) data;
            return data;
        }

        public bool parse_value (
            string text, bool first, out double val,
            DateFormat date_format = DateFormat.YEAR_MONTH_DAY, unichar separator = '.'
        ) throws ParseError {
            if (first) datetime = DateTimeUnit.looks_like_date (text);
            if (!datetime) return try_evaluate_string (text, out val, separator);
            if (DateTimeUnit.parse_date (text, date_format, out val)) return true;
            if (!DateTimeUnit.looks_like_date (text)) return false;
            throw new ParseError.INVALID (_("Could not read \"%s\" as a date").printf (text.strip ()));
        }
    }

    /**
     * Reader class for parsing column-based text files
     */
    private class ColumnsReader {
        private ImportSettings settings;
        private unichar separator;
        private DateFormat date_format;
        private Regex delimiter_regex;
        private bool strip_lines;

        private ColumnsItemSettings[] items;
        private Gtk.Bitset used_indices = new Gtk.Bitset.empty ();
        private uint64 n_used_indices;
        private Column[] columns;
        private int value_size = 0;

        public ColumnsReader (ImportSettings settings) throws ParseError {
            this.settings = settings;
            var separator = ColumnsSeparator.parse (settings.get_string ("separator"));
            this.separator = separator.as_unichar ();
            this.date_format = DateFormat.parse (settings.get_string ("date-format"));

            var iter = settings.get_value ("items").iterator ();
            items = new ColumnsItemSettings[iter.n_children ()];
            for (int i = 0; i < items.length; i++) {
                var item_settings = ColumnsItemSettings ();
                item_settings.load_from_variant (iter.next_value ());
                items[i] = item_settings;

                if (!item_settings.single_column) {
                    used_indices.add (item_settings.column_x);
                }
                used_indices.add (item_settings.column_y);
                if (item_settings.use_yerr) {
                    used_indices.add (item_settings.yerr_index);
                }
                if (item_settings.use_xerr) {
                    used_indices.add (item_settings.xerr_index);
                }
            }
            this.n_used_indices = used_indices.get_size ();

            this.columns = new Column[n_used_indices];
            for (uint i = 0; i < n_used_indices; i++) {
                columns[i] = new Column ();
            }
            foreach (ColumnsItemSettings item_settings in items) {
                if (!item_settings.single_column) {
                    columns[get_rank (item_settings.column_x)].requests++;
                }
                columns[get_rank (item_settings.column_y)].requests++;
                if (item_settings.use_xerr) {
                    columns[get_rank (item_settings.xerr_index)].requests++;
                }
                if (item_settings.use_yerr) {
                    columns[get_rank (item_settings.yerr_index)].requests++;
                }
            }

            var delimiter_enum = ColumnsDelimiter.parse (settings.get_string ("delimiter"));
            this.strip_lines = delimiter_enum == ColumnsDelimiter.WHITESPACE;
            unowned string pattern = delimiter_enum.to_regex_pattern (settings.get_string ("custom-delimiter"));

            try {
                this.delimiter_regex = new Regex (pattern);
            } catch (RegexError e) {
                throw new ParseError.PARSE_ERROR (e.message);
            }
        }

        public void parse () throws ParseError {
            int skip_rows = settings.get_int ("skip-rows");
            int max_index = (int) used_indices.get_maximum ();

            DataInputStream stream = null;

            try {
                stream = new DataInputStream (settings.file.read ());

                string? line;
                int line_number = 0;
                var bitset_iter = Gtk.BitsetIter ();
                uint column_index;
                uint column_rank;
                double val;

                int array_size = columns[0].data.length;

                while ((line = stream.read_line ()) != null) {
                    if (++line_number <= skip_rows || line.strip ().length == 0) continue;
                    if (strip_lines) line = line.strip ();

                    string[] str_values = delimiter_regex.split_full (line, -1, 0, 0, (int) max_index + 2);
                    if (str_values.length < max_index + 1 && value_size > 0) {
                        throw new ParseError.PARSE_ERROR (
                            _("Index error in %s, cannot access index %d on line %d, only %d columns were found")
                            .printf (settings.filename, max_index, line_number, str_values.length)
                        );
                    }

                    // if we reach capacity, grow the arrays.
                    if (value_size == array_size) {
                        array_size *= 2;
                        foreach (weak Column column in columns) {
                            column.data.resize (array_size);
                        }
                    }

                    // We assume, that we have at least one valid index
                    bitset_iter.init_first (used_indices, out column_index);
                    column_rank = 0;
                    do {
                        if (column_index >= str_values.length) break;
                        unowned string text = str_values[column_index];
                        if (columns[column_rank].parse_value (text, value_size == 0, out val, date_format, separator)
                            && value_size >= 0) {
                            columns[column_rank++].data[value_size] = val;
                            continue;
                        };

                        // If the data cannot be parsed, treat as header.
                        // But only if there is not already data present
                        if (value_size > 0) {
                            throw new ParseError.PARSE_ERROR (
                                _("Cannot import from file, bad value on line %d").printf (line_number)
                            );
                        }
                        columns[column_rank++].header = (owned) str_values[column_index];
                        // prevent leading 0 in data
                        value_size = -1;
                    } while (bitset_iter.next (out column_index));
                    value_size++;
                }

                // shrink to actual size
                foreach (weak Column column in columns) {
                    column.data.resize (value_size);
                }

                stream.close ();
                if (value_size == 0) throw new ParseError.INVALID (_("The file does not contain any data points"));
            } catch (ParseError e) {
                throw e;
            } catch (Error e) {
                warning ("Failed to parse %s: %s", settings.filename, e.message);
                throw new ParseError.PARSE_ERROR (_("Failed to parse file: %s").printf (e.message));
            }
        }

        public ItemList add_items (StyleParameters style) throws ParseError {
            var itemlist = new ItemList ();

            foreach (var item_settings in items) {
                uint yrank = get_rank (item_settings.column_y);
                string ylabel = (owned) columns[yrank].header;
                Vector ydata = new Vector (columns[yrank].get_data ());

                Vector? xerr = item_settings.use_xerr ? new Vector (columns[get_rank (item_settings.xerr_index)].get_data ()) : null;
                Vector? yerr = item_settings.use_yerr ? new Vector (columns[get_rank (item_settings.yerr_index)].get_data ()) : null;

                string xlabel;
                Unit xunit = Unit.get_default ();
                Vector xdata;
                if (item_settings.single_column) {
                    xlabel = "";
                    try {
                        Ast equation = expression_to_ast (item_settings.equation);
                        xdata = MathTools.evaluate_expression (equation, ydata.length, "n");
                    } catch (MathError e) {
                        throw new ParseError.INVALID (e.message);
                    }
                } else {
                    uint xrank = get_rank (item_settings.column_x);
                    xlabel = (owned) columns[xrank].header;
                    xdata = new Vector (columns[xrank].get_data ());
                    if (columns[xrank].datetime) {
                        xunit = DateTimeUnit.get_default ();
                    } else if (date_format == DateFormat.UNIX) {
                        for (int i = 0; i < xdata.length; i++) {
                            xdata.data[i] = DateTimeUnit.from_unix_time (xdata.data[i]);
                        }
                        xunit = DateTimeUnit.get_default ();
                    }
                }

                Item item = new DataItem (style, (owned) xdata, (owned) ydata, (owned) xerr, (owned) yerr) {
                    xlabel = xlabel,
                    ylabel = ylabel,
                    xunit = xunit,
                    yunit = columns[yrank].datetime ? DateTimeUnit.get_default () : Unit.get_default (),
                    name = settings.filename,
                };
                itemlist.add (item);
            }

            return itemlist;
        }

        private uint get_rank (uint val) {
            uint current;
            uint rank = 0;
            var bitset_iter = Gtk.BitsetIter ();
            bitset_iter.init_first (used_indices, out current);
            do {
                if (current == val) return rank;
                rank++;
            } while (bitset_iter.next (out current));
            assert_not_reached ();
        }
    }
}
