// SPDX-License-Identifier: GPL-3.0-or-later
namespace Graphs {
    public errordomain MathError {
        SYNTAX,
        UNKNOWN_FUNCTION,
        DOMAIN,
        INVALID
    }

    private enum TokenType {
        NUMBER,
        OPERATOR,
        IDENT,
        LPAREN,
        RPAREN,
        END
    }
}
