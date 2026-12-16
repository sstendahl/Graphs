// SPDX-License-Identifier: GPL-3.0-or-later
namespace Graphs {
    public class DataHolder : Object {
        private double[] _xdata;
        private double[] _ydata;
        private double[]? _xerr;
        private double[]? _yerr;

        public DataHolder (owned double[] xdata, owned double[] ydata, owned double[]? xerr, owned double[]? yerr) {
            _xdata = (owned) xdata;
            _ydata = (owned) ydata;
            _xerr = (owned) xerr;
            _yerr = (owned) yerr;
        }

        public DataHolder.empty () {
            _xdata = new double[0];
            _ydata = new double[0];
            _xerr = null;
            _yerr = null;
        }

        public unowned double[] get_xdata () {
            return _xdata;
        }

        public unowned double[] get_ydata () {
            return _ydata;
        }

        public unowned double[]? get_xerr () {
            return _xerr;
        }

        public unowned double[]? get_yerr () {
            return _yerr;
        }

        public Bytes get_xdata_b () {
            return new Bytes ((uint8[]) _xdata);
        }

        public Bytes get_ydata_b () {
            return new Bytes ((uint8[]) _ydata);
        }

        public Bytes? get_xerr_b () {
            return _xerr == null ? null : new Bytes ((uint8[]) _xerr);
        }

        public Bytes? get_yerr_b () {
            return _yerr == null ? null : new Bytes ((uint8[]) _yerr);
        }

        public Variant to_variant () {
            var type = new VariantType ("ad");
            var xdata_builder = new VariantBuilder (type);
            var ydata_builder = new VariantBuilder (type);
            var xerr_builder = _xerr == null ? null : new VariantBuilder (type);
            var yerr_builder = _yerr == null ? null : new VariantBuilder (type);

            for (uint i = 0; i < _xdata.length; i++) {
                xdata_builder.add ("d", _xdata[i]);
                ydata_builder.add ("d", _ydata[i]);
                if (xerr_builder != null)
                    xerr_builder.add ("d", _xerr[i]);
                if (yerr_builder != null)
                    yerr_builder.add ("d", _yerr[i]);
            }

            return new Variant (
                "(adadmadmad)",
                xdata_builder,
                ydata_builder,
                xerr_builder,
                yerr_builder
            );
        }

        public DataHolder.from_variant (Variant variant) {
            var xdata = variant.get_child_value (0);
            var ydata = variant.get_child_value (1);
            var xerr = variant.get_child_value (2);
            var yerr = variant.get_child_value (3);

            uint n = (uint) xdata.n_children ();

            _xdata = new double[n];
            _ydata = new double[n];
            _xerr = xerr.is_of_type (new VariantType ("mad")) ? null : new double[n];
            _yerr = yerr.is_of_type (new VariantType ("mad")) ? null : new double[n];

            for (uint i = 0; i < n; i++) {
                _xdata[i] = xdata.get_child_value (i).get_double ();
                _ydata[i] = ydata.get_child_value (i).get_double ();
                if (_xerr != null)
                    _xerr[i] = xerr.get_child_value (i).get_double ();
                if (_yerr != null)
                    _yerr[i] = yerr.get_child_value (i).get_double ();
            }
        }
    }

    public enum DataLinestyle {
        NONE,
        SOLID,
        DOTTED,
        DASHED,
        DASHDOT;

        public unowned string to_style () {
            EnumClass enumc = (EnumClass) typeof (DataLinestyle).class_ref ();
            unowned EnumValue? eval = enumc.get_value (this);
            return eval.value_nick;
        }

        public static DataLinestyle from_style (string style) {
            EnumClass enumc = (EnumClass) typeof (DataLinestyle).class_ref ();
            unowned EnumValue? eval = enumc.get_value_by_nick (style);
            return (DataLinestyle) eval.value;
        }
    }

    public enum DataMarkerstyle {
        NONE,
        POINT,
        PIXEL,
        CIRCLE,
        TRIANGLE_DOWN,
        TRIANGLE_UP,
        TRIANGLE_LEFT,
        TRIANGLE_RIGHT,
        OCTAGON,
        SQUARE,
        PENTAGON,
        STAR,
        HEXAGON_1,
        HEXAGON_2,
        PLUS,
        X,
        DIAMOND,
        THIN_DIAMOND,
        VERTCAL_LINE,
        HORIZONTAL_LINE,
        FILLED_PLUS,
        FILLED_X;

        private const string[] STYLE_VALUES = {"none", ".", ",", "o", "v", "^", "<", ">", "8", "s", "p", "*", "h", "H", "+", "x", "D", "d", "|", "_", "P", "X"};

        public unowned string to_style () {
            return STYLE_VALUES[this];
        }

        public static DataMarkerstyle from_style (string style) {
            for (int i = 0; i < STYLE_VALUES.length; i++) {
                if (STYLE_VALUES[i] == style) return i;
            }
            assert_not_reached ();
        }
    }

    public enum DataPlotType {
        LINE,
        STAIRS,
        BARS,
        STEMS;

        public unowned string to_style () {
            EnumClass enumc = (EnumClass) typeof (DataPlotType).class_ref ();
            unowned EnumValue? eval = enumc.get_value (this);
            return eval.value_nick;
        }

        public static DataPlotType from_style (string style) {
            EnumClass enumc = (EnumClass) typeof (DataPlotType).class_ref ();
            unowned EnumValue? eval = enumc.get_value_by_nick (style);
            return (DataPlotType) eval.value;
        }
    }

    public enum DataStepPosition {
        PRE,
        MID,
        POST;

        public unowned string to_style () {
            EnumClass enumc = (EnumClass) typeof (DataStepPosition).class_ref ();
            unowned EnumValue? eval = enumc.get_value (this);
            return eval.value_nick;
        }

        public static DataStepPosition from_style (string style) {
            EnumClass enumc = (EnumClass) typeof (DataStepPosition).class_ref ();
            unowned EnumValue? eval = enumc.get_value_by_nick (style);
            return (DataStepPosition) eval.value;
        }
    }

    public enum DataBarAlign {
        CENTER,
        LEFT_EDGE,
        RIGHT_EDGE;

        public unowned string to_style () {
            EnumClass enumc = (EnumClass) typeof (DataBarAlign).class_ref ();
            unowned EnumValue? eval = enumc.get_value (this);
            return eval.value_nick;
        }

        public static DataBarAlign from_style (string style) {
            EnumClass enumc = (EnumClass) typeof (DataBarAlign).class_ref ();
            unowned EnumValue? eval = enumc.get_value_by_nick (style);
            return (DataBarAlign) eval.value;
        }
    }

    public class DataItem : Item, LegendableItem {
        public DataBarAlign baralign { get; set; default = CENTER; }
        public double barwidth { get; set; default = 0.8; }
        public DataHolder data { get; set; default = new DataHolder.empty (); }
        public bool downsample { get; set; default = true; }
        public string edgecolor { get; set; default = "#000000"; }
        public double edgewidth { get; set; default = 0; }
        public bool errbarsabove { get; set; default = false; }
        public double errcapsize { get; set; default = 0; }
        public double errcapthick { get; set; default = 1; }
        public string errcolor { get; set; default = ""; }
        public double errlinewidth { get; set; default = 1; }
        public bool legend { get; set; default = true; }
        public DataLinestyle linestyle { get; set; default = 1; }
        public double linewidth { get; set; default = 3; }
        public DataMarkerstyle markerstyle { get; set; default = 0; }
        public double markersize { get; set; default = 7; }
        public DataPlotType plottype { get; set; default = LINE; }
        public bool showxerr { get; set; default = true; }
        public bool showyerr { get; set; default = true; }
        public DataStepPosition stepposition { get; set; default = MID; }

        construct {
            typename = _("Dataset");
        }

        public DataItem (StyleParameters parameters, owned double[] xdata, owned double[] ydata, owned double[]? xerr = null, owned double[]? yerr = null) {
            Object (
                data: new DataHolder ((owned) xdata, (owned) ydata, (owned) xerr, (owned) yerr)
            );
            override (parameters);
        }

        private static StylePropertyBinding[] bindings = {
            {"linestyle", (s) => s.linestyle},
            {"linewidth", (s) => s.linewidth},
            {"markerstyle", (s) => s.markerstyle},
            {"markersize", (s) => s.markersize},
            {"plottype", (s) => s.plottype},
            {"stepposition", (s) => s.stepposition},
            {"barwidth", (s) => s.barwidth},
            {"baralign", (s) => s.baralign},
            {"edgewidth", (s) => s.edgewidth},
            {"edgecolor", (s) => s.edgecolor},
            {"errbarsabove", (s) => s.errorbar_barsabove},
            {"errcapsize", (s) => s.errorbar_capsize},
            {"errcapthick", (s) => s.errorbar_capthick},
            {"errlinewidth", (s) => s.errorbar_linewidth}
        };

        protected override unowned StylePropertyBinding[]? get_property_bindings () {
            return bindings;
        }

        public unowned double[] get_xdata () {
            return data.get_xdata ();
        }

        public unowned double[] get_ydata () {
            return data.get_ydata ();
        }

        public bool exceeds_downsample_threshold () {
            return get_xdata ().length >= DOWNSAMPLE_THRESHOLD;
        }

        public bool has_xerr () {
            return data.get_xerr () != null;
        }

        public bool has_yerr () {
            return data.get_yerr () != null;
        }
    }
}
