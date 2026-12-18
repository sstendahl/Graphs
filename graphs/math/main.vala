// SPDX-License-Identifier: GPL-3.0-or-later
namespace Graphs {
    /**
     * Try evaluating a string to a double.
     * returns true if successfully parsed.
     */
    public static bool try_evaluate_string (string expression, out double? result = null, unichar decimal_separator = '.') {
        try {
            var ast = AstParser.instance ().parse (expression, decimal_separator);
            result = Evaluator.instance ().eval_ast (ast);
            return true;
        } catch (Error e) {
            result = 0;
            return false;
        }
    }

    /**
     * Evaluate a string to a double.
     */
    public static double evaluate_string (string expression) throws MathError {
        var ast = AstParser.instance ().parse (expression);
        return Evaluator.instance ().eval_ast (ast);
    }

    [CCode (cname = "ipow", cheader_filename = "math/array_evaluator.h")]
    private extern double ipow (double base, int exp);
}
