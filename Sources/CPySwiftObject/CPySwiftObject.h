//
//  _PySwiftObject.h
//  
//
//  Created by CodeBuilder on 21/01/2024.
//

#ifndef CPySwiftObject_h
#define CPySwiftObject_h

//#include <Python/Python.h>
#include "CPython.h"

// Keep C linkage when this header is imported by Swift targets with C++ interop
// enabled; otherwise the macro-generated calls bind to C++-mangled symbols.
#ifdef __cplusplus
extern "C" {
#endif

typedef struct {
	PyObject_HEAD
	PyObject* dict;
	void* swift_ptr;
} PySwiftObject;

PyModuleDef_Base _PyModuleDef_HEAD_INIT;

//long PySwiftObject_dict_offset;
long PySwiftObject_size;

PyObject* PySwiftObject_New(PyTypeObject *type, PyObject *x, PyObject* y);
PyObject* PySwiftObject_Create(PyTypeObject *type, void *swift_object);
PySwiftObject* _PySwiftObject_Create(PyTypeObject *type, void *swift_object);
PyObject* _PySwiftObject_New(PyTypeObject *type);
PySwiftObject* PySwiftObject_Cast(PyObject* o);

// The end of a tp_dealloc, after the Swift object was released: drops the
// instance __dict__ and gives the object's memory back through tp_free.
void PySwiftObject_Free(PySwiftObject *self);

// The datetime.datetime type. datetime.h keeps its imported API in a variable
// that is private to each file including it, so Swift cannot read the copy
// another file filled in: this one imports the API itself on first use.
// NULL, with a Python error set, if the datetime module cannot be imported.
PyTypeObject* PySwift_DateTimeType(void);

//inline
void* PyObject_AS_SwiftPtr(PyObject* o);


typedef struct {
    PyObject_HEAD
    PyObject* dict;
    void* swift_ptr;
    int swift_info;
} PySwiftObject_A;

typedef struct {
    PyObject_HEAD
    PyObject* dict;
    void* swift_ptr;
    PyObject* sub_class;
} PySwiftObject_B;

typedef struct {
    PyObject_HEAD
    PyObject* dict;
    void* swift_ptr;
    int swift_info;
    PyObject* sub_class;
} PySwiftObject_AB;

typedef struct {
    PyObject_HEAD
    PyObject* dict;
    void* swift_ptr;
    int swift_info;
    PyObject* sub_classes[2];
} PySwiftObject_AB2;

typedef struct {
    PyObject_HEAD
    PyObject* dict;
    void* swift_ptr;
    int swift_info;
    PyObject* sub_classes[3];
} PySwiftObject_AB3;

typedef struct {
    PyObject_HEAD
    PyObject* dict;
    void* swift_ptrs[2];
    int swift_info;
} PySwiftObject2;

#ifdef __cplusplus
}
#endif

#endif /* CPySwiftObject_h */
