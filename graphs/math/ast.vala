// SPDX-License-Identifier: GPL-3.0-or-later
namespace Graphs {
    public enum Operator {
        MUL,
        DIV,
        ADD,
        SUB,
        POW,
        FACT,
        SUPERSCRIPT;

        public int precedence () {
            switch (this) {
                case ADD: return 1;
                case SUB: return 1;
                case MUL: return 2;
                case DIV: return 2;
                // 3 is used for unary
                case POW: return 4;
                case FACT: return 5;
                case SUPERSCRIPT: return 5;
                default: assert_not_reached ();
            }
        }
    }

    public enum Ident {
        // constants
        PI,
        E,
        INF,
        I,

        // trig
        SIN, COS, TAN, COT, SEC, CSC,
        SIND, COSD, TAND, COTD, SECD, CSCD,

        // inverse trig
        ASIN, ACOS, ATAN, ACOT, ASEC, ACSC,
        ASIND, ACOSD, ATAND, ACOTD, ASECD, ACSCD,

        // hyperbolic
        SINH, COSH, TANH, COTH, SECH, CSCH,

        // inverse hyperbolic
        ASINH, ACOSH, ATANH, ACOTH, ASECH, ACSCH,

        // misc math
        LN,
        LOG2,
        LOG10,
        SQRT,
        EXP,
        ABS,

        CUSTOM
    }

    public enum ExpressionType {
        NUMBER,
        CONSTANT,
        VARIABLE,
        UNARY,
        BINARY,
        POSTFIX,
        FUNCTION;
    }

    [Compact (opaque = true)]
    public class Expression {
        private ExpressionType _type;

        private Expression _left = null;
        private Expression _right = null;

        // This value will either be an Ident or an Operator, but as we only
        // need one at a time, save space reserving just a single uint.
        private uint _enum;
        private double _val;
        private string _name;

        public Expression.number (double v) {
            this._type = ExpressionType.NUMBER;
            this._val = v;
        }

        public Expression.constant (Ident c) {
            this._type = ExpressionType.CONSTANT;
            this._enum = c;
        }

        public Expression.variable (owned string n) {
            this._type = ExpressionType.VARIABLE;
            this._name = (owned) n;
        }

        public Expression.unary (Operator op, owned Expression e) {
            this._type = ExpressionType.UNARY;
            this._enum = op;
            this._right = (owned) e;
        }

        public Expression.binary (owned Expression l, Operator op, owned Expression r) {
            this._type = ExpressionType.BINARY;
            this._left = (owned) l;
            this._enum = op;
            this._right = (owned) r;
        }

        public Expression.postfix (owned Expression e, Operator op) {
            this._type = ExpressionType.POSTFIX;
            this._left = (owned) e;
            this._enum = op;
        }

        public Expression.function (Ident id, owned Expression arg) {
            this._type = ExpressionType.FUNCTION;
            this._enum = id;
            this._right = (owned) arg;
        }

        public ExpressionType type () {
            return _type;
        }

        public unowned Expression left () {
            return _left;
        }

        public unowned Expression right () {
            return _right;
        }

        public double val () {
            if (_type == ExpressionType.NUMBER) return _val;

            switch ((Ident) _enum) {
                case Ident.PI: return Math.PI;
                case Ident.E: return Math.E;
                case Ident.INF: return double.INFINITY;
                case Ident.I: return double.NAN;
                default: assert_not_reached ();
            }
        }

        public unowned string name () {
            return _name;
        }

        public void set_name (owned string name) {
            this._name = (owned) name;
        }

        public Operator op () {
            return (Operator) _enum;
        }

        public Ident ident () {
            return (Ident) _enum;
        }
    }

    public class Ast {
        private Expression _root;

        public Ast (owned Expression root) {
            this._root = (owned) root;
        }

        public unowned Expression root () {
            return _root;
        }
    }
}
