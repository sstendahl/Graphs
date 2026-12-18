#define PY_SSIZE_T_CLEAN
#define PY_ARRAY_UNIQUE_SYMBOL GRAPHS_ARRAY_API

#include <Python.h>
#include <numpy/arrayobject.h>
#include <pygobject.h>

#include "vector.h"

static PyMethodDef module_methods[]
    = { { "vector_to_ndarray", vector_to_ndarray, METH_O,
          "Get a readonly ndarray referencing the original data." },
        { "ndarray_to_vector", ndarray_to_vector, METH_O,
          "Construct a new vector given an ndarray or sequence." },
        { NULL, NULL, 0, NULL } };

static struct PyModuleDef module_definition = {
  PyModuleDef_HEAD_INIT,
  .m_name = "_utilities",
  .m_doc = "C helper",
  .m_size = -1,
  .m_methods = module_methods,
};

PyMODINIT_FUNC
PyInit__utilities (void)
{
  pygobject_init (-1, -1, -1);

  if (PyArray_ImportNumPyAPI () < 0)
    return NULL;

  return PyModule_Create (&module_definition);
}
