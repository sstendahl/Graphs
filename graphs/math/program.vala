// SPDX-License-Identifier: GPL-3.0-or-later
namespace Graphs {
    public enum OpCode {
        // control
        PUSH_CONST,
        PUSH_X,

        // basic operands
        ADD,
        SUB,
        MUL,
        DIV,
        POW,
        IPOW,

        // pre and postfix
        NEG,
        INV,
        FACT,

        // trig
        SIN,
        COS,
        TAN,
        ASIN,
        ACOS,
        ATAN,

        // hyperbolic
        SINH,
        COSH,
        TANH,
        ASINH,
        ACOSH,
        ATANH,

        // misc
        LN,
        LOG2,
        LOG10,
        SQRT,
        EXP,
        ABS
    }

    [Compact (opaque = true)]
    public class Program {
        private OpCode[] _program;
        private double[] _data;
        private int _plen;
        private HashTable<string, Gtk.Bitset> _parameters;

        public Program (
            owned OpCode[] program, owned double[] data, int plen,
            owned HashTable<string, Gtk.Bitset> parameters
        ) {
            this._program = (owned) program;
            this._data = (owned) data;
            this._plen = plen;
            this._parameters = (owned) parameters;
        }

        public void set_parameter (string name, double val) {
            unowned var slots = _parameters.lookup (name);
            if (slots == null) return;

            uint i;
            var iter = Gtk.BitsetIter ();
            iter.init_first (slots, out i);
            do {
                _data[i] = val;
            } while (iter.next (out i));
        }

        public void set_parameters (string[] names, double[] values) requires (names.length == values.length) {
            for (uint i = 0; i < names.length; i++) {
                set_parameter (names[i], values[i]);
            }
        }

        public Vector eval (Vector input) {
            var output = new Vector.empty (input.length);
            eval_array (_program, _data, _plen, input.data, output.data, input.length);
            return output;
        }

        [CCode (cname = "eval_array", cheader_filename = "math/array_evaluator.h")]
        private static extern void eval_array (
            [CCode (array_length = false)]
            OpCode[] program,
            [CCode (array_length = false)]
            double[] data,
            size_t plen,
            [CCode (array_length = false)]
            double[] xdata,
            [CCode (array_length = false)]
            double[] ydata,
            size_t n
        );
    }
}
