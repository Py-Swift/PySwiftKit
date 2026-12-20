//
//  PyRange.swift
//  PySwiftKit
//
import CPython

nonisolated(unsafe) let PyRange = {
    let builtins = PyEval_GetBuiltins()!
    //pyPrint(builtins)
    let range = PyDict_GetItemString(builtins, "range")
    assert(range != nil)
    return range!
}()

public func PyRange_new(start: Int, stop: Int) throws -> PyPointer {
    
    let pystart = PyLong_FromLong(start)
    let pystop = PyLong_FromLong(stop)
    defer {
        Py_DecRef(pystart)
        Py_DecRef(pystop)
    }
    guard
        let pystart, let pystop,
        let pyrange = PyObject_Vectorcall(PyRange, [pystart, pystop], 2, nil)
    else {
        throw PyErrorNote.capturing(.typeError)
    }
    return pyrange
}
