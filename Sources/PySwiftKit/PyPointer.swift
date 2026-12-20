//
//  PyPointer.swift
//  PySwiftKit
//

@preconcurrency import CPython



public extension PyPointer {
    nonisolated(unsafe) static let None: Self =  __Py_None__
    nonisolated(unsafe) static var True: Self = __Py_True__
    nonisolated(unsafe) static var False: Self = __Py_False__
    
    nonisolated(unsafe) static var PyExc_NotImplementedError: Self = CPython.PyExc_NotImplementedError
    nonisolated(unsafe) static var PyExc_IndexError: Self = CPython.PyExc_IndexError
}

public extension PyPointer {
    var newRef: Self { Py_NewRef(self) }
}
