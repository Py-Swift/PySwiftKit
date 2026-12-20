//
//  PyDeserialize+Set.swift
//  PySwiftKit
//

import CPython
import PySwiftKit


extension Set: PyDeserialize where Element: PyDeserialize {
    public static func casted(from object: PyPointer) throws -> Set<Element> {
        guard PyObject_TypeCheck(object, .PySet) else { throw pyCastError(expected: "set", got: object) }
        guard let iter = PyObject_GetIter(object) else {
            throw PyErrorNote.capturing(.typeError, printing: false)
        }
        defer { Py_DecRef(iter) }
        var set = Set<Element>()
        // PyIter_Next hands out a new reference each time.
        while let next = PyIter_Next(iter) {
            defer { Py_DecRef(next) }
            set.insert(try .casted(from: next))
        }
        return set
    }
    
    public static func casted(unsafe object: PyPointer) throws -> Set<Element> {
        guard let iter = PyObject_GetIter(object) else {
            throw PyErrorNote.capturing(.typeError, printing: false)
        }
        defer { Py_DecRef(iter) }
        var set = Set<Element>()
        // PyIter_Next hands out a new reference each time.
        while let next = PyIter_Next(iter) {
            defer { Py_DecRef(next) }
            set.insert(try .casted(from: next))
        }
        return set
    }
}
