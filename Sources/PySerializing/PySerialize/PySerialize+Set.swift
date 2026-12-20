//
//  PySerialize+Set.swift
//  PySwiftKit
//
import CPython
import PySwiftKit

extension Set: PySerialize where Element: PySerialize {
    public func pyPointer() -> PyPointer {
        let pyset = PySet_New(nil)!
        for element in self {
            let py_element = element.pyPointer()
            PySet_Add(pyset, py_element)
            Py_DecRef(py_element)
        }
        return pyset
    }
}

