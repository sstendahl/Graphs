// SPDX-License-Identifier: GPL-3.0-or-later
namespace Graphs {
    public class DataHolder : Object {
        private VectorPair _xydata;
        private Vector? _xerr;
        private Vector? _yerr;

        public uint length { get { return _xydata.length; } }

        public DataHolder (owned Vector xdata, owned Vector ydata, owned Vector? xerr = null, owned Vector? yerr = null) {
            _xydata = new VectorPair ((owned) xdata, (owned) ydata);
            _xerr = (owned) xerr;
            _yerr = (owned) yerr;
        }

        public DataHolder.empty () {
            _xydata = new VectorPair.empty ();
            _xerr = null;
            _yerr = null;
        }

        public unowned Vector get_xdata () {
            return _xydata.a;
        }

        public unowned Vector get_ydata () {
            return _xydata.b;
        }

        public unowned VectorPair get_xydata () {
            return _xydata;
        }

        public unowned Vector? get_xerr () {
            return _xerr;
        }

        public unowned Vector? get_yerr () {
            return _yerr;
        }

        public Variant to_variant () {
            var type = new VariantType ("ad");
            return new Variant.tuple ({
                _xydata.a.to_variant (),
                _xydata.a.to_variant (),
                new Variant.maybe (type, _xerr?.to_variant ()),
                new Variant.maybe (type, _yerr?.to_variant ())
            });
        }

        public DataHolder.from_variant (Variant variant) {
            var xdata = new Vector.from_variant (variant.get_child_value (0));
            var ydata = new Vector.from_variant (variant.get_child_value (1));
            _xydata = new VectorPair (xdata, ydata);

            Variant? xerr = variant.get_child_value (2).get_maybe ();
            Variant? yerr = variant.get_child_value (3).get_maybe ();
            _xerr = xerr == null ? null : new Vector.from_variant (xerr);
            _yerr = yerr == null ? null : new Vector.from_variant (yerr);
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

        public DataItem (StyleParameters parameters, owned Vector xdata, owned Vector ydata, owned Vector? xerr = null, owned Vector? yerr = null) {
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

        public unowned Vector get_xdata () {
            return data.get_xdata ();
        }

        public unowned Vector get_ydata () {
            return data.get_ydata ();
        }

        public unowned VectorPair get_xydata () {
            return data.get_xydata ();
        }

        public bool exceeds_downsample_threshold () {
            return data.length >= DOWNSAMPLE_THRESHOLD;
        }

        public bool has_xerr () {
            return data.get_xerr () != null;
        }

        public bool has_yerr () {
            return data.get_yerr () != null;
        }
    }
}
