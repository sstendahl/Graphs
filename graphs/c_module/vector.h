#pragma once

#define PY_SSIZE_T_CLEAN
#include <Python.h>

PyObject *vector_to_ndarray (PyObject *self, PyObject *py_vector);
PyObject *ndarray_to_vector (PyObject *self, PyObject *py_array);
