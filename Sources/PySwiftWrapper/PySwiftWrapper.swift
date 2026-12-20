//
//  PySwiftWrapper.swift
//  PySwiftKit
//
import Foundation
import PyWrapperInfo
import PySerializing
import PySwiftKit
import PyProtocols
import CPython
// An `async` @PyMethod or @PyFunction expands to code that makes a
// PySwiftCoroutine, so whoever has the macros has that too.
@_exported import PySwiftConcurrency


@attached(peer)
public macro PyMethod(kwargs: Kwargs = .none) = #externalMacro(module: "PySwiftGenerators", type: "PeerDummy")

@attached(peer, names: arbitrary)
public macro PyFunction(name: String? = nil) = #externalMacro(module: "PySwiftGenerators", type: "PySwiftFuncWrapper")

@attached(member, names: arbitrary)
@attached(extension, names: arbitrary)
@attached(peer, names: prefixed(PyInit_))
public macro PyModule(name: String? = nil) = #externalMacro(module: "PySwiftGenerators", type: "PySwiftModuleGenerator")


@attached(peer)
public macro PySubModule(name: String? = nil) = #externalMacro(module: "PySwiftGenerators", type: "PeerDummy")

@attached(
    peer,
    names:
        suffixed(_tp_new),
        suffixed(_tp_init),
        suffixed(_tp_dealloc),
        suffixed(_tp_hash),
        suffixed(_tp_str),
        suffixed(_tp_repr),
        suffixed(_tp_as_async),
        suffixed(_tp_as_sequence),
        suffixed(_tp_as_mapping),
        suffixed(_tp_as_number),
        suffixed(_tp_as_buffer),
        suffixed(_buffer_procs),
        suffixed(_PyMethodDefs),
        suffixed(_PyGetSetDefs),
        suffixed(_PyType),
        suffixed(_pyTypeObject),
        named(shared)
)

@attached(member, names: arbitrary)
@attached(
    extension,
    conformances:
        PyClassProtocol,
    names: arbitrary
)

@attached(memberAttribute)
public macro PyClass(
    name: String? = nil,
    unretained: Bool = false,
    bases: [PyClassBase] = [],
    base_type: PyClassBaseType = .none,
    external: Bool = false,
    self_ref: Bool = false,
    swift_mode: SwiftMode = .v5,
) = #externalMacro(module: "PySwiftGenerators", type: "PySwiftClassGenerator")

@attached(member, names: arbitrary)
public macro PyClassByExtension(
    name: String? = nil,
    unretained: Bool = false,
    bases: [PyClassBase] = [],
    expr: String? = nil,
    external: Bool = false,
    swift_mode: SwiftMode = .v5
) = #externalMacro(module: "PySwiftGenerators", type: "PySwiftClassGenerator")


@attached(peer)
public macro PyInit() = #externalMacro(module: "PySwiftGenerators", type: "PeerDummy")

/// Exposes a property of a `@PyClass` type to Python.
///
/// - Parameters:
///   - name: The attribute's name in Python. Defaults to the Swift property's name.
///   - readonly: `true` leaves out the setter, so assigning from Python raises `AttributeError`.
///     A `let` or a getter-only computed property is read-only either way.
@attached(peer)
public macro PyProperty(name: String? = nil, readonly: Bool = false) = #externalMacro(module: "PySwiftGenerators", type: "PyPropertyAttribute")

@attached(member, names: arbitrary)
@attached(
    extension,
    conformances:
        PyDeserialize,
    names: arbitrary
)
public macro PyContainer(
    name: String? = nil,
    weak_ref: Bool = false,
    swift_mode: SwiftMode = .v5
) = #externalMacro(module: "PySwiftGenerators", type: "PyContainerMacro")


extension PyModuleProtocol {
    public typealias PySerializableType = PySerializable
    //public static var pyserializableTypes: [(PySerializable).Type] { [] }
}
