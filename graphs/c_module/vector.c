#define NO_IMPORT_PYGOBJECT
#define PY_ARRAY_UNIQUE_SYMBOL GRAPHS_ARRAY_API
#define NO_IMPORT_ARRAY

#include "vector.h"

#include <numpy/arrayobject.h>
#include <pygobject.h>

#include "../graphs.h"

PyObject *
vector_to_ndarray (PyObject *Py_UNUSED (self), PyObject *py_vector)
{
  if (py_vector == Py_None)
    Py_RETURN_NONE;

  if (!pygobject_check (py_vector, &PyGObject_Type))
    goto typeerr;

  GObject *object = pygobject_get (py_vector);
  if (object == NULL || !GRAPHS_IS_VECTOR (object))
    goto typeerr;

  GraphsVector *vector = GRAPHS_VECTOR (object);

  npy_intp dims[1] = { (npy_intp)graphs_vector_get_length (vector) };
  PyArrayObject *array = (PyArrayObject *)PyArray_SimpleNewFromData (
      1, dims, NPY_DOUBLE, vector->data);

  if (array == NULL)
    return NULL;

  PyArray_CLEARFLAGS (array, NPY_ARRAY_WRITEABLE);

  Py_INCREF (py_vector);
  if (PyArray_SetBaseObject (array, py_vector) < 0)
    {
      Py_DECREF (array);
      return NULL;
    }

  return (PyObject *)array;

typeerr:
  PyErr_SetString (PyExc_TypeError, "expected a Graphs.Vector");
  return NULL;
}

PyObject *
ndarray_to_vector (PyObject *Py_UNUSED (self), PyObject *py_array)
{
  if (py_array == Py_None)
    Py_RETURN_NONE;

  /* Convert the input to a NumPy array. This also handles Python
   * sequences such as lists and tuples. */
  PyArrayObject *array = (PyArrayObject *)PyArray_FromAny (
      py_array,
      PyArray_DescrFromType (NPY_DOUBLE),
      1,
      1,
      NPY_ARRAY_CARRAY_RO | NPY_ARRAY_FORCECAST,
      NULL);

  if (array == NULL)
    return NULL;

  npy_intp length = PyArray_DIM (array, 0);

  GraphsVector *vector = graphs_vector_new_empty (length);
  if (vector == NULL)
    {
      Py_DECREF (array);
      return PyErr_NoMemory ();
    }

  memcpy (vector->data, PyArray_DATA (array), length * sizeof (gdouble));

  Py_DECREF (array);

  PyObject *wrapper = pygobject_new (G_OBJECT (vector));
  g_object_unref (vector);
  return wrapper;
}
