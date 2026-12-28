# SPDX-License-Identifier: GPL-3.0-or-later
"""Curve fitting module."""
from gi.repository import Graphs

from graphs import utilities
from graphs.math import ast

import numpy

from scipy.optimize import _minpack, curve_fit

import sympy


def fit_curve(
    problem: Graphs.FitProblem,
    result: Graphs.FitResult,
) -> Graphs.CurveFittingError:
    """Solve a Curve Fitting Problem."""
    free_vars = problem.free_vars
    x_data, y_data = utilities.get_xydata(problem.data)
    fitting_params = problem.parameters
    p0 = list(map(lambda x: x.get_initial(), fitting_params))
    lower_bounds = list(map(lambda x: x.get_lower_bound(), fitting_params))
    upper_bounds = list(map(lambda x: x.get_upper_bound(), fitting_params))
    symbolic = ast.sympify(problem.expression)
    program = problem.program

    try:
        def func(x, *params):
            program.set_parameters(free_vars, params)
            vector = utilities.ndarray_to_vector(x)
            return utilities.vector_to_ndarray(program.eval(vector))

        params, param_cov = curve_fit(
            func, x_data, y_data,
            p0=p0,
            bounds=(lower_bounds, upper_bounds),
            nan_policy="omit",
            method=problem.optimization,
        )
    except (RuntimeError, _minpack.error):
        return Graphs.CurveFittingError.CONVERGENCE
    except (ValueError, ZeroDivisionError, OverflowError):
        return Graphs.CurveFittingError.DOMAIN
    except TypeError:
        return Graphs.CurveFittingError.SINGULAR

    if numpy.any(numpy.isinf(param_cov)):
        return Graphs.CurveFittingError.SINGULAR

    result.set_parameters(params)
    result.set_covars(param_cov.flatten())
    result.set_derivatives([
        str(sympy.diff(symbolic, sympy.Symbol(name)))
        for name in free_vars
    ])

    # Substitute each free variables with the calculated value.
    values = dict(zip(free_vars, params))
    result.fitted_equation = str(sympy.simplify(symbolic.subs(values)))

    gradient = sympy.Matrix([
        sympy.diff(symbolic, sympy.Symbol(name)) for name in free_vars
    ]).subs(values)
    result.variance = str(gradient.dot(sympy.Matrix(param_cov) * gradient))

    return Graphs.CurveFittingError.NONE
