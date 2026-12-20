//
//  PySerialize+PyPointer.swift
//  PySwiftKit
//
import CPython
import PySwiftKit

extension PyPointer: PySerialize {
    /// A new reference to the same object, as every other `pyPointer()` returns one.
    public func pyPointer() -> PyPointer {
        Py_NewRef(self)
    }
}

