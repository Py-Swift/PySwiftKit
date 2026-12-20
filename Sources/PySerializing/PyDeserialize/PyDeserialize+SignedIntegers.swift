//
//  PyDeserialize+SignedIntegers.swift
//  PySwiftKit
//

import CPython
import PySwiftKit


extension PyDeserialize where Self: SignedInteger {
    public static func casted(unsafe object: PyPointer) throws -> Self {
        .init(truncatingIfNeeded: try pyLongChecked(PyLong_AsLong(object)))
    }
    
    public static func casted(from object: PyPointer) throws -> Self {
        guard PyObject_TypeCheck(object, .PyLong) else { throw pyCastError(expected: "int", got: object) }
        return .init(truncatingIfNeeded: try pyLongChecked(PyLong_AsLong(object)))
    }
}


extension Int: PyDeserialize {
    public static func casted(from object: PyPointer) throws -> Self {
        guard PyObject_TypeCheck(object, .PyLong) else { throw pyCastError(expected: "int", got: object) }
        return try pyLongChecked(PyLong_AsLong(object))
    }
    public static func casted(unsafe object: PyPointer) throws -> Self {
        try pyLongChecked(PyLong_AsLong(object))
    }
}

extension Int64: PyDeserialize {
    public static func casted(from object: PyPointer) throws -> Self {
        guard PyObject_TypeCheck(object, .PyLong) else { throw pyCastError(expected: "int", got: object) }
        return try pyLongChecked(PyLong_AsLongLong(object))
    }
    public static func casted(unsafe object: PyPointer) throws -> Self {
        try pyLongChecked(PyLong_AsLongLong(object))
    }
}

extension Int32: PyDeserialize {
    public static func casted(from object: PyPointer) throws -> Self {
        guard PyObject_TypeCheck(object, .PyLong) else { throw pyCastError(expected: "int", got: object) }
        return try pyLongChecked(PyLong_AsInt(object))
    }
    public static func casted(unsafe object: PyPointer) throws -> Self {
        try pyLongChecked(PyLong_AsInt(object))
    }
}

extension Int16: PyDeserialize {}
extension Int8: PyDeserialize {}
