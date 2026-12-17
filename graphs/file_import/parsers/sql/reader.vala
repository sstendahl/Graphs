// SPDX-License-Identifier: GPL-3.0-or-later
namespace Graphs {
    private const double SQLITE_UNIX_EPOCH = 2440587.5;

    /**
     * Database reader class that handles all database operations
     */
    private class DatabaseReader : Object {
        private Sqlite.Database db;
        public string[] table_names;
        private ImportSettings settings;

        public DatabaseReader (ImportSettings settings) throws ParseError {
            this.settings = settings;
            string file_path = settings.file.get_path ();
            if (Sqlite.Database.open (file_path, out db) != Sqlite.OK) {
                throw new ParseError.PARSE_ERROR (
                    "Failed to open SQL Database: %s".printf (db.errmsg ())
                );
            }
            this.table_names = get_table_names ();
        }

        public string[] get_columns (string table_name) throws ParseError {
            var columns = new Array<string> ();
            Sqlite.Statement stmt;

            string sql = "PRAGMA table_info(`%s`)".printf (table_name);
            if (db.prepare_v2 (sql, -1, out stmt) != Sqlite.OK) {
                throw new ParseError.PARSE_ERROR (
                    "Failed to retrieve SQL Column names: %s".printf (db.errmsg ())
                );
            }
            while (stmt.step () == Sqlite.ROW) {
                columns.append_val (stmt.column_text (1));
            }
            return (owned) columns.data;
        }

        public string[] get_numeric_columns (string table_name, bool datetime_only = false) throws ParseError {
            var columns = new Array<string> ();
            Sqlite.Statement stmt;

            string sql = "PRAGMA table_info(`%s`)".printf (table_name);
            if (db.prepare_v2 (sql, -1, out stmt) != Sqlite.OK) {
                throw new ParseError.PARSE_ERROR (
                    "Failed to retrieve SQL Column names: %s".printf (db.errmsg ())
                );
            }
            while (stmt.step () == Sqlite.ROW) {
                unowned string col_name = stmt.column_text (1);
                string col_type = stmt.column_text (2).ascii_up ();

                if ((!datetime_only && is_numeric_type (col_type))
                    || is_datetime_type (col_type) || holds_dates (table_name, col_name)) {
                    columns.append_val (col_name);
                }
            }
            return (owned) columns.data;
        }

        private bool holds_dates (string table_name, string column_name) {
            Sqlite.Statement stmt;
            string sql = "SELECT `%s` FROM `%s` WHERE `%s` IS NOT NULL LIMIT 1".printf (column_name, table_name, column_name);
            if (db.prepare_v2 (sql, -1, out stmt) != Sqlite.OK || stmt.step () != Sqlite.ROW) return false;
            double days;
            return stmt.column_type (0) == Sqlite.TEXT
                && DateTimeUnit.parse_date (stmt.column_text (0), DateFormat.YEAR_MONTH_DAY, out days);
        }

        private bool is_numeric_type (string type) {
            return "INT" in type ||
                   "REAL" in type ||
                   "FLOAT" in type ||
                   "DOUBLE" in type ||
                   "NUMERIC" in type ||
                   "DECIMAL" in type;
        }

        private bool is_datetime_type (string type) {
            return "DATE" in type || "TIME" in type;
        }

        public void set_default_selection () throws ParseError {
            if (table_names.length == 0) {
                throw new ParseError.PARSE_ERROR ("No tables found in database");
            }
            unowned string first_table = table_names[0];
            string[] columns = get_numeric_columns (first_table);

            settings.set_string ("table-name", first_table);
            if (columns.length == 0) {
                settings.set_string ("x-column", "");
                settings.set_string ("y-column", "");
                settings.set_string ("xerr-column", "");
                settings.set_string ("yerr-column", "");
            }
            else {
                settings.set_string ("x-column", columns[0]);
                settings.set_string ("y-column", columns[0]);
                settings.set_string ("xerr-column", columns[0]);
                settings.set_string ("yerr-column", columns[0]);
            }
        }

        private Vector get_column_data (string table_name, string column_name, bool datetime = false, bool unix_time = false) throws ParseError {
            double[] result = new double[64];
            int n_results = 0;
            Sqlite.Statement stmt;
            string sql = "SELECT `%s` FROM `%s`".printf (column_name, table_name);

            if (db.prepare_v2 (sql, -1, out stmt) != Sqlite.OK) {
                throw new ParseError.PARSE_ERROR (
                    "Failed to prepare SQL statement: %s".printf (db.errmsg ())
                );
            }

            while (stmt.step () == Sqlite.ROW) {
                if (n_results == result.length) {
                    result.resize (result.length * 2);
                }

                double val;
                if (!datetime) {
                    val = stmt.column_double (0);
                } else if (stmt.column_type (0) == Sqlite.TEXT) {
                    unowned string text = stmt.column_text (0);
                    if (!DateTimeUnit.parse_date (text, DateFormat.YEAR_MONTH_DAY, out val)) {
                        throw new ParseError.INVALID (_("Could not read \"%s\" as a date").printf (text));
                    }
                } else if (stmt.column_type (0) == Sqlite.FLOAT && !unix_time) {
                    val = stmt.column_double (0) - SQLITE_UNIX_EPOCH;
                    if (DateTimeUnit.to_datetime (val) == null) {
                        throw new ParseError.INVALID (_("Could not read \"%s\" as a date").printf (stmt.column_text (0)));
                    }
                } else {
                    val = DateTimeUnit.from_unix_time (stmt.column_double (0));
                }
                result[n_results++] = val;
            }

            result.resize (n_results);

            return new Vector (result);
        }

        private string[] get_table_names () throws ParseError {
            var names = new Array<string> ();
            Sqlite.Statement stmt;
            string sql = "SELECT name FROM sqlite_master WHERE type='table' AND name NOT LIKE 'sqlite_%'";
            if (db.prepare_v2 (sql, -1, out stmt) != Sqlite.OK) {
                throw new ParseError.PARSE_ERROR (
                    "Failed to get SQL Table names: %s".printf (db.errmsg ())
                );
            }
            while (stmt.step () == Sqlite.ROW) {
                names.append_val (stmt.column_text (0));
            }
            return (owned) names.data;
        }

        public ItemList parse (ImportSettings settings, StyleParameters style) throws ParseError {
            string table_name = settings.get_string ("table-name");
            if (get_numeric_columns (table_name).length == 0) {
                unowned string msg = _("Could not import data from table \"%s\", no numeric columns were found");
                throw new ParseError.INVALID (msg.printf (table_name));
            }

            string x_column = settings.get_string ("x-column");
            string y_column = settings.get_string ("y-column");
            string[] datetime_columns = get_numeric_columns (table_name, true);
            bool unix_time = settings.get_boolean ("unix-time");
            bool x_datetime = unix_time || x_column in datetime_columns;
            bool y_datetime = y_column in datetime_columns;
            Vector xdata = get_column_data (table_name, x_column, x_datetime, unix_time);
            Vector ydata = get_column_data (table_name, y_column, y_datetime);

            if (xdata.length == 0) throw new ParseError.INVALID (_("No data found in table column"));

            Vector? xerr = null;
            Vector? yerr = null;
            if (settings.get_boolean ("use-xerr"))
                xerr = get_column_data (table_name, settings.get_string ("xerr-column"));
            if (settings.get_boolean ("use-yerr"))
                yerr = get_column_data (table_name, settings.get_string ("yerr-column"));

            ItemList items = new ItemList ();
            DataItem item = new DataItem (style, (owned) xdata, (owned) ydata, (owned) xerr, (owned) yerr) {
                xlabel = x_column,
                ylabel = y_column,
                xunit = x_datetime ? DateTimeUnit.get_default () : Unit.get_default (),
                yunit = y_datetime ? DateTimeUnit.get_default () : Unit.get_default (),
                name = x_column + " vs " + y_column,
            };
            items.add (item);
            return items;
        }
    }
}
