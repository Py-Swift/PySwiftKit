//
//  PropertyTestClass.swift
//  PySwiftKit
//
@preconcurrency import CPython
@preconcurrency import PySwiftKit

@testable import PySerializing
@testable import PySwiftWrapper


final class PropertyTestBox {
    var value: Double
    init(_ value: Double) { self.value = value }
}

/// Covers the arguments of `@PyProperty`: `name:` and `readonly:`.
@PyClass
final class PropertyTestClass: @unchecked Sendable {
    
    @PyInit
    init() {}
    
    /// A stored `var` that Python must not assign to.
    @PyProperty(readonly: true)
    var title: String = "knob"
    
    let box = PropertyTestBox(0.5)
    
    /// The box's content, under the box's own name in Python.
    @PyProperty(name: "value")
    var py_value: Double {
        get { box.value }
        set { box.value = newValue }
    }
    
    @PyProperty(name: "ident", readonly: true)
    var py_ident: Int = 7
    
    @PyProperty(name: "label", readonly: false)
    var py_label: String = "a"
    
    /// No arguments: the Swift name, with a setter.
    @PyProperty
    var plain: Int = 1
}
