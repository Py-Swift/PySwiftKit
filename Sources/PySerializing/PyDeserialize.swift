//
//  PyDeserialize.swift
//  PySwiftKit
//
//  Created by CodeBuilder on 23/10/2025.
//
import CPython
import PySwiftKit


public protocol PyDeserialize {
    static func casted(from object: PyPointer) throws -> Self
    static func casted(unsafe object: PyPointer) throws -> Self
}

extension PyDeserialize {
    public static func consumedCast(from object: PyPointer) throws -> Self {
        // consumed also when the cast throws
        defer { Py_DecRef(object) }
        return try Self.casted(from: object)
    }
    
    public static func consumedCast(unsafe object: PyPointer) throws -> Self {
        defer { Py_DecRef(object) }
        return try Self.casted(unsafe: object)
    }
}

public func PyTuple_GetItem<T>(_ tuple: PyPointer, index: Int) throws -> T where T: PyDeserialize {
    guard let result = PyTuple_GetItem(tuple, index) else {
        throw PyErrorNote.capturing(.indexError)
    }
    
    return try T.casted(from: result)
}

public func PyDict_GetItem<T>(_ dict: PyPointer, key: String) throws -> T where T: PyDeserialize {
    // PyDict_GetItemString hands out a borrowed reference and raises nothing.
    guard let result = key.withCString({PyDict_GetItemString(dict, $0)}) else {
        throw PyErrorNote.noting(.keyError, key)
    }
    return try T.casted(from: result)
}

public func PyObject_GetAttr<T>(_ object: PyPointer, key: String) throws -> T where T: PyDeserialize {
    guard let result = key.withCString({PyObject_GetAttrString(object, $0)}) else {
        throw PyErrorNote.capturing(.attributeError)
    }
    defer { Py_DecRef(result)}
    return try T.casted(from: result)
}

//extension PyDeserialize where Self: RawRepresentable, Self.RawValue: PyDeserialize {
//    public init(object: PyPointer) throws {
//        //guard let raw = Self(rawValue: try RawValue(object: object)) else {
//        guard let raw = Self(rawValue: try RawValue.casted(from: object)) else {
//            //throw PythonError.type("\(RawValue.self)")
//            throw PyStandardException.keyError
//        }
//        self = raw
//    }
//}
public extension PyPointer {
    func castedTo<T: PyDeserialize>() throws -> T {
        try T.casted(from: self)
    }
}
