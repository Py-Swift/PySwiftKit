//
//  PyDeserialize+FloatingPoint.swift
//  PySwiftKit
//

import CPython
import PySwiftKit

extension PyDeserialize where Self: BinaryFloatingPoint {
    public static func casted(unsafe object: PyPointer) throws -> Self {
        .init(PyFloat_AS_DOUBLE(object))
    }
    
    public static func casted(from object: PyPointer) throws -> Self {
        guard PyObject_TypeCheck(object, .PyFloat) else { throw pyCastError(expected: "float", got: object) }
        return .init(PyFloat_AS_DOUBLE(object))
    }
}

extension Double: PyDeserialize {
    public static func casted(unsafe object: PyPointer) throws -> Self {
        PyFloat_AS_DOUBLE(object)
    }
    
    public static func casted(from object: PyPointer) throws -> Self {
        guard PyObject_TypeCheck(object, .PyFloat) else { throw pyCastError(expected: "float", got: object) }
        return PyFloat_AS_DOUBLE(object)
    }
}

extension Float32: PyDeserialize {}

#if (os(macOS) && arch(arm64)) || os(iOS)
@available(iOS 16,macOS 11, *)
extension Float16: PyDeserialize {}
#endif


#if os(macOS) || os(iOS)
import CoreFoundation
extension CGFloat: PyDeserialize {
    public static func casted(unsafe object: PyPointer) throws -> Self {
        PyFloat_AS_DOUBLE(object)
    }

    public static func casted(from object: PyPointer) throws -> Self {
        guard PyObject_TypeCheck(object, .PyFloat) else { throw pyCastError(expected: "float", got: object) }
        return PyFloat_AS_DOUBLE(object)
    }
}
#else
// CGFloat isn't Foundation's on Linux/Android — alias it to Double, which
// already conforms above, so no separate extension is needed here.
fileprivate typealias CGFloat = Double
#endif
