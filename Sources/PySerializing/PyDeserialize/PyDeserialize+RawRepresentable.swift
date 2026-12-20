//
//  PyDeserialize+RawRepresentable.swift
//  PySwiftKit
//

import CPython
import PySwiftKit

extension PyDeserialize where Self: RawRepresentable, RawValue: PyDeserialize {
    public static func casted(from object: PyPointer) throws -> Self {
        let rawValue = try RawValue.casted(from: object)
        guard
            let representable: Self = .init(rawValue: rawValue)
        else { throw PyErrorNote.noting(.typeError, "\(rawValue) is not a value of \(Self.self)") }
        return representable
    }
    
    public static func casted(unsafe object: PyPointer) throws -> Self {
        let rawValue = try RawValue.casted(unsafe: object)
        guard
            let representable: Self = .init(rawValue: rawValue)
        else { throw PyErrorNote.noting(.typeError, "\(rawValue) is not a value of \(Self.self)") }
        return representable
    }
}

