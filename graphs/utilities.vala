// SPDX-License-Identifier: GPL-3.0-or-later
namespace Graphs {
    /**
     * Get value at axis fraction.
     *
     * Obtain the selected value of an axis given at which percentage (in terms
     * of fraction) of the length this axis is selected given the start and end
     * range of this axis.
     */
    public static double get_value_at_fraction (
        double fraction,
        double start,
        double end,
        Scale scale
    ) {
        switch (scale) {
            case Scale.LINEAR:
            case Scale.RADIANS:
                return start + fraction * (end - start);
            case Scale.LOG: {
                double log_start = Math.log10 (start);
                double log_end = Math.log10 (end);
                double log_range = log_end - log_start;
                double log_value = log_start + log_range * fraction;
                return Math.pow (10d, log_value);
            }
            case Scale.LOG2: {
                double log_start = Math.log2 (start);
                double log_end = Math.log2 (end);
                double log_range = log_end - log_start;
                double log_value = log_start + log_range * fraction;
                return Math.pow (2d, log_value);
            }
            case Scale.SQUAREROOT: {
                double sqrt_start = Math.fmax (0d, Math.sqrt (start));
                double sqrt_end = Math.sqrt (end);
                double sqrt_range = sqrt_end - sqrt_start;
                // Square root value does not really work for negative fractions
                double sqrt_value = sqrt_start + sqrt_range * Math.fmax (0d, fraction);
                return sqrt_value * sqrt_value;
            }
            case Scale.INVERSE: {
                // Adjust start if needed
                double adjusted_start = start;
                if (start <= 0d && end > 0d) {
                    adjusted_start = end / 10d;
                }
                double scaled_range = 1d / adjusted_start - 1d / end;
                return 1d / (1d / end + fraction * scaled_range);
            }
            default: assert_not_reached ();
        }
    }

    /**
     * Get fraction of axis at absolute value.
     *
     * Obtain the fraction of the total length of the selected axis a specific
     * value corresponds to given the start and end range of the axis.
     */
    public static double get_fraction_at_value (
        double val,
        double start,
        double end,
        Scale scale
    ) {
        switch (scale) {
            case Scale.LINEAR:
            case Scale.RADIANS:
                return (val - start) / (end - start);
            case Scale.LOG: {
                double log_start = Math.log10 (start);
                double log_end = Math.log10 (end);
                double log_value = Math.log10 (val);
                double log_range = log_end - log_start;
                return (log_value - log_start) / log_range;
            }
            case Scale.LOG2: {
                double log_start = Math.log2 (start);
                double log_end = Math.log2 (end);
                double log_value = Math.log2 (val);
                double log_range = log_end - log_start;
                return (log_value - log_start) / log_range;
            }
            case Scale.SQUAREROOT: {
                double adjusted_start = Math.fmax (0d, start);
                double sqrt_start = Math.sqrt (adjusted_start);
                double sqrt_end = Math.sqrt (end);
                double sqrt_value = Math.sqrt (val);
                double sqrt_range = sqrt_end - sqrt_start;
                return (sqrt_value - sqrt_start) / sqrt_range;
            }
            case Scale.INVERSE: {
                double adjusted_start = start;
                if (start <= 0d && end > 0d) {
                    adjusted_start = end / 10d;
                }
                double scaled_range = 1d / adjusted_start - 1d / end;
                // Calculate the scaled percentage corresponding to the data point
                double scaled_data_point = 1d / val;
                return (scaled_data_point - 1d / end) / scaled_range;
            }
            default: assert_not_reached ();
        }
    }

    namespace Tools {
        /**
         * Convert a value to a variant for serialization.
         */
        public Variant? value_to_variant (Value val) {
            var type = val.type ();

            if (type == typeof (DataHolder))
                return ((DataHolder) val).to_variant ();
            if (type == typeof (FillHolder))
                return ((FillHolder) val).to_variant ();
            if (type == typeof (Ast)) {
                return new Variant.string (ast_to_expression ((Ast) val));
            }
            if (type == typeof (Unit))
                return new Variant.string (((Unit) val.get_object ()).name);

            if (type.is_enum ())
                return new Variant.int32 (val.get_enum ());

            switch (type) {
                case Type.STRING:
                    return new Variant.string (val.get_string ());
                case Type.BOOLEAN:
                    return new Variant.boolean (val.get_boolean ());
                case Type.INT:
                    return new Variant.int32 (val.get_int ());
                case Type.UINT:
                    return new Variant.int32 ((int) val.get_uint ());
                case Type.DOUBLE:
                    return new Variant.double (val.get_double ());
                case Type.FLOAT:
                    return new Variant.double ((double) val.get_float ());
                default:
                    return null;
            }
        }

        /**
         * Convert a serialized variant to a value.
         */
        public Value? variant_to_value (Variant variant, Type type) {
            Value val = Value (type);

            if (type == typeof (DataHolder))
                return new DataHolder.from_variant (variant);
            if (type == typeof (FillHolder))
                return new FillHolder.from_variant (variant);
            if (type == typeof (Ast)) {
                try {
                    return expression_to_ast (variant.get_string ());
                } catch (MathError e) { return null; }
            }
            if (type == typeof (Unit))
                return Unit.from_name (variant.get_string ());

            if (type.is_enum ()) {
                val.set_enum (variant.get_int32 ());
            } else {
                switch (type) {
                    case Type.STRING:
                        val.set_string (variant.get_string ());
                        break;
                    case Type.BOOLEAN:
                        val.set_boolean (variant.get_boolean ());
                        break;
                    case Type.INT:
                        val.set_int (variant.get_int32 ());
                        break;
                    case Type.UINT:
                        val.set_uint ((uint) variant.get_int32 ());
                        break;
                    case Type.DOUBLE:
                        val.set_double (variant.get_double ());
                        break;
                    case Type.FLOAT:
                        val.set_float ((float) variant.get_double ());
                        break;
                    default:
                        return null;
                }
            }

            return val;
        }

        /**
         * Serialize a property of an object to GVariant.
         */
        public Variant? serialize_property (Object object, string prop) {
            ParamSpec? pspec = object.get_class ().find_property (prop);
            if (pspec == null) return null;

            Value val = Value (pspec.value_type);
            object.get_property (prop, ref val);

            return value_to_variant (val);
        }

        /**
         * Deserialize a property of an object from GVariant.
         */
        public bool deserialize_property (Object object, string prop, Variant variant) {
            ParamSpec? pspec = object.get_class ().find_property (prop);
            if (pspec == null) return false;

            var val = variant_to_value (variant, pspec.value_type);
            if (val == null) return false;

            object.set_property (prop, val);
            return true;
        }

        /**
         * Reset a settings instance to default values.
         */
        public void reset_settings (Settings settings) {
            foreach (unowned string key in settings.settings_schema.list_keys ()) {
                settings.reset (key);
            }
        }

        /**
         * Convert a color in hex representation to Gdk.RGBA
         */
        public Gdk.RGBA hex_to_rgba (string hex) {
            var rgba = Gdk.RGBA ();
            rgba.parse (hex);
            return rgba;
        }

        /**
         * Convert a Gdk.RGBA to a color in hex representation
         */
        public string rgba_to_hex (Gdk.RGBA rgba) {
            return "#%02x%02x%02x".printf (
                (uint)(rgba.red * 255),
                (uint)(rgba.green * 255),
                (uint)(rgba.blue * 255)).ascii_up ();
        }

        /**
         * Calculate luminance of a color in hex representation.
         */
        public double get_luminance_from_hex (string hex) {
            return get_luminance_from_rgba (hex_to_rgba (hex));
        }

        private double get_srgb (double color) {
            if (color <= 0.03928) {
                return color / 12.92;
            } else return Math.pow ((color + 0.055) / 1.055, 2.4);
        }

        /**
         * Calculate luminance of a Gdk.RGBA
         */
        public double get_luminance_from_rgba (Gdk.RGBA rgba) {
            double r = get_srgb (rgba.red);
            double g = get_srgb (rgba.green);
            double b = get_srgb (rgba.blue);

            return 0.2126 * r + 0.7152 * g + 0.0722 * b;
        }

        /**
         * Get the contrast between two colors
         */
        public double get_contrast (Gdk.RGBA bg_color, Gdk.RGBA fg_color) {
            double bg_luminance = get_luminance_from_rgba (bg_color);
            double fg_luminance = get_luminance_from_rgba (fg_color);
            double min_value = double.min (bg_luminance, fg_luminance) + 0.05;
            double max_value = double.max (bg_luminance, fg_luminance) + 0.05;
            return max_value / min_value;
        }

        public string get_duplicate_string (string original, string[] used) {
            if (!(original in used)) return original;
            string old_str = original;
            try {
                var regex = new Regex ("(?P<string>.+) \\(\\d+\\)");
                MatchInfo info;
                if (regex.match (original, 0, out info)) {
                    old_str = info.fetch_named ("string");
                }
            } catch {}
            uint i = 1;
            while (true) {
                string new_str = @"$old_str ($i)";
                if (!(new_str in used)) return new_str;
                i++;
            }
        }

        /**
         * Get the platforms config directory
         */
        public File get_config_directory () throws Error {
            var main_directory = File.new_for_path (Environment.get_user_config_dir ());
            return main_directory.get_child_for_display_name ("graphs");
        }

        /**
         * Get the filename of a file
         */
        public string get_filename (File file) {
            try {
                FileInfo info = file.query_info (
                    "standard::display-name",
                    FileQueryInfoFlags.NONE
                );
                return info.get_display_name ();
            } catch {
                return file.get_basename ();
            }
        }

        /**
         * Build a dialog from `dialogs.blp`
         */
        public Object build_dialog (string name) {
            string path = "/se/sjoerd/Graphs/ui/dialogs/" + name.replace ("_", "-") + ".ui";
            var builder = new Gtk.Builder.from_resource (path);
            return builder.get_object (name + "_dialog");
        }

        /**
         * Open the containing folder of a file
         */
        public void open_file_location (File file) {
            var file_launcher = new Gtk.FileLauncher (file);
            file_launcher.open_containing_folder.begin (null, null);
        }

        /**
         * Create a file filter matching the suffixes.
         */
        public Gtk.FileFilter create_file_filter (string name, ...) {
            var file_filter = new Gtk.FileFilter () { name = name };
            var l = va_list ();
            while (true) {
                unowned string? suffix = l.arg ();
                if (suffix == null) break;
                file_filter.add_suffix (suffix);
            }
            return file_filter;
        }

        /**
         * Create a catchall filter
         */
        public Gtk.FileFilter create_all_filter () {
            var all_filter = new Gtk.FileFilter () { name = _("All Files")};
            all_filter.add_pattern ("*");
            return all_filter;
        }

        /**
         * Create a ListStore with given FileFilters.
         */
        public ListStore create_file_filters (bool add_all, ...) {
            var list_store = new ListStore (typeof (Gtk.FileFilter));
            var l = va_list ();
            while (true) {
                Gtk.FileFilter? filter = l.arg ();
                if (filter == null) break;
                list_store.append (filter);
            }
            if (add_all) list_store.append (create_all_filter ());
            return list_store;
        }

        /**
         * Get the friendly path of a file.
         */
        string get_friendly_path (File file) {
            string uri = file.get_uri ();
            Uri parsed;
            try {
                parsed = Uri.parse (uri, UriFlags.NONE);
            } catch (UriError error) {
                return "";
            }

            string path = Uri.unescape_string (parsed.get_path ());
            unowned string host = parsed.get_host ();
            string full_path = Path.build_filename (host + path);
            string filepath = Path.get_dirname (full_path);

#if LINUX
            // Check if this is a document portal path and query the real host path from the file itself
            int uid = (int) Posix.getuid ();
            string doc_portal = @"/run/user/$uid/doc/";
            if (filepath.has_prefix (doc_portal)) {
                string fallback = _("Document Portal");

                FileInfo info;
                try {
                    info = file.query_info ("xattr::document-portal.host-path", FileQueryInfoFlags.NONE);
                } catch (Error e) {
                    return fallback;
                }

                string? host_path = info.get_attribute_string ("xattr::document-portal.host-path");
                if (host_path != null) {
                    // Early portal versions added a "\x00" suffix, trim it if present
                    int len = host_path.length;
                    if (len > 4 && host_path.has_suffix ("\\x00")) {
                        host_path = host_path.substring (0, len - 4);
                    }
                    filepath = Path.get_dirname (host_path);
                } else {
                    return fallback;
                }
            }

            unowned string home = Environment.get_home_dir ();
            if (filepath.has_prefix (home)) {
                filepath = "~" + filepath.substring (home.length);
                if (filepath == "~") {
                    filepath = "~/";
                }
            }
#endif

            return filepath;
        }

        /**
         * Convert an integer to an alphabetic representation.
         * example: 27 -> AA
         *
         * often used in spreadsheets.
         */
        public static string int_to_alpha (int i) {
            StringBuilder result = new StringBuilder ();
            int num = i + 1;
            while (num > 0) {
                int remainder = (num - 1) % 26;
                result.prepend_c ((char) ('A' + remainder));
                num = (num - 1) / 26;
            }
            return result.free_and_steal ();
        }

        /**
         * Convert an alphabetic representation to an integer.
         * example: AA -> 27
         *
         * often used in spreadsheets.
         */
        public static int alpha_to_int (string label) {
            int index = 0;
            for (int i = 0; i < label.length; i++) {
                char c = label[i];
                if (!c.isalpha ()) return -1;
                index = index * 26 + (c.tolower () - 'a' + 1);
            }
            return index - 1;
        }

        /**
         * Convert a Pango Style to a friendly string.
         */
        public static unowned string font_style_to_string (Pango.Style style) {
            EnumClass enumc = (EnumClass) typeof (Pango.Style).class_ref ();
            unowned EnumValue? eval = enumc.get_value (style);
            return eval.value_nick;
        }

        /**
         * Convert a Pango Style to a friendly string.
         */
        public static unowned string font_variant_to_string (Pango.Variant variant) {
            EnumClass enumc = (EnumClass) typeof (Pango.Variant).class_ref ();
            unowned EnumValue? eval = enumc.get_value (variant);
            return eval.value_nick;
        }
    }
}
