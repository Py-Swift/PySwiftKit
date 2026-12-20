//
//  _PySwiftObject.c
//  
//
//  Created by CodeBuilder on 21/01/2024.
//

#include "CPySwiftObject.h"

PyModuleDef_Base _PyModuleDef_HEAD_INIT = PyModuleDef_HEAD_INIT;

//long PySwiftObject_dict_offset = offsetof(PySwiftObject, dict);
long PySwiftObject_size = sizeof(PySwiftObject);

const unsigned int PySwiftKit_PythonVersionHex = PY_VERSION_HEX;

PySwiftObject* PySwiftObject_Cast(PyObject* o) {
	return (PySwiftObject *) o;
}

//inline
void* PyObject_AS_SwiftPtr(PyObject* o) {
    return ((PySwiftObject *) o)->swift_ptr;
}

PyObject* PySwiftObject_New(PyTypeObject *type, PyObject *x, PyObject* y) {
    return type->tp_alloc(type, 0);
}

PySwiftObject* _PySwiftObject_Create(PyTypeObject *type, void *swift_ptr) {
    PySwiftObject *o = (PySwiftObject *)(type->tp_alloc(type, 0));
    o->swift_ptr = swift_ptr;
    return o;
}

PyObject* PySwiftObject_Create(PyTypeObject *type, void *swift_ptr) {
    PySwiftObject *o = (PySwiftObject *)(type->tp_alloc(type, 0));
    o->swift_ptr = swift_ptr;
    return (PyObject*)o;
}

PyObject* _PySwiftObject_New(PyTypeObject *type) {
    return type->tp_alloc(type, 0);
}

void PySwiftObject_Free(PySwiftObject *self) {
    Py_CLEAR(self->dict);
    Py_TYPE(self)->tp_free((PyObject *)self);
}

PyTypeObject* PySwift_DateTimeType(void) {
    if (PyDateTimeAPI == NULL) {
        PyDateTime_IMPORT;
    }
    return PyDateTimeAPI ? PyDateTimeAPI->DateTimeType : NULL;
}
