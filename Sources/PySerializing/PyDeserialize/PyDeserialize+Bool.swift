//
//  PyDeserialize+Bool.swift
//  PySwiftKit
//

import CPython
import PySwiftKit

extension Bool: PyDeserialize {
    
    public static func casted(unsafe object: PyPointer) throws -> Bool {
        if object == .True {
            true
        } else if object == .False {
            false
        } else {
            throw pyCastError(expected: "bool", got: object)
        }
    }
    
    public static func casted(from object: PyPointer) throws -> Bool {
        if object == .True {
            true
        } else if object == .False {
            false
        } else {
            throw pyCastError(expected: "bool", got: object)
        }
    }
}
