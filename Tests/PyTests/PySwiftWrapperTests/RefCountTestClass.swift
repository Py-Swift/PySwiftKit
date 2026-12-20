//
//  RefCountTestClass.swift
//  PySwiftKit
//
//  Fixtures for the reference-count and error-message tests: one of every
//  kind of generated wrapper, with as little behaviour as possible.
//

@preconcurrency import CPython
@preconcurrency import PySwiftKit
@testable import PySerializing
@testable import PySwiftWrapper
import Foundation

enum FixtureError: Error {
    case plain
    case detailed(reason: String)
}

struct FixtureLocalizedError: LocalizedError {
    var errorDescription: String? { "the fixture could not finish its work" }
}

struct FixtureDescribedError: Error, CustomStringConvertible {
    var description: String { "fixture described error" }
}

enum FixtureColor: String, PyDeserialize {
    case red, green
}

/// A `PyException` of the app's own: raised in Python as `LookupError`.
struct FixtureLookupError: PyException {
    let name: String
    func pyException() -> PyPointer { PyExc_LookupError }
}

@PyClass
final class RefCountTestClass: @unchecked Sendable {

    /// Instances whose Swift side is alive.
    nonisolated(unsafe) static var liveCount = 0

    /// Targets of the `@PyCall` functions below. Owned.
    var _call_back: PyPointer?
    var _call_back_result: PyPointer?
    var _call_back_object: PyPointer?

    @PyInit
    init() {
        Self.liveCount += 1
    }

    deinit {
        Self.liveCount -= 1
        _call_back?.decRef()
        _call_back_result?.decRef()
        _call_back_object?.decRef()
        stored?.decRef()
    }

    @PyMethod
    static func live_count() -> Int { liveCount }

    // MARK: arguments and results

    @PyMethod
    func take_object(_ obj: PyPointer) {}

    @PyMethod
    func echo_object(_ obj: PyPointer) -> PyPointer { obj.newRef }

    @PyMethod
    func echo_optional(_ obj: PyPointer?) -> PyPointer? { obj?.newRef }

    @PyMethod
    func take_two(_ a: PyPointer, _ b: PyPointer) {}

    @PyMethod
    func take_int(_ value: Int) -> Int { value + 1 }

    @PyMethod
    func take_string(_ value: String) -> String { value + "!" }

    @PyMethod
    func take_list(_ values: [String]) -> [String] { values }

    @PyMethod
    func take_dict(_ values: [String: Int]) -> [String: Int] { values }

    @PyMethod
    func take_mixed(_ a: Int, _ b: String, _ c: PyPointer) -> String { "\(a)\(b)" }

    @PyMethod
    func maybe_string(_ wanted: Bool) -> String? { wanted ? "here" : nil }

    @PyMethod
    func wrap_in_list(_ obj: PyPointer) -> [PyPointer] { [obj, obj] }

    @PyMethod
    func nothing() -> PyPointer? { nil }

    // MARK: properties

    @PyProperty
    var number: Int = 0

    @PyProperty
    var text: String = "text"

    @PyProperty
    var items: [String] = []

    /// Holds a reference of its own to whatever Python assigns.
    @PyProperty
    var stored: PyPointer?

    // MARK: calling back into Python

    @PyMethod
    func set_callbacks(_ plain: PyPointer, _ result: PyPointer, _ object: PyPointer) {
        _call_back?.decRef()
        _call_back_result?.decRef()
        _call_back_object?.decRef()
        _call_back = plain.newRef
        _call_back_result = result.newRef
        _call_back_object = object.newRef
    }

    @PyCall
    func call_back(text: String, obj: PyPointer)

    @PyCall
    func call_back_result(value: Int) throws -> Int

    @PyCall
    func call_back_object(obj: PyPointer) throws -> PyPointer

    @PyMethod
    func run_callback(_ obj: PyPointer) {
        call_back(text: "from swift", obj: obj)
    }

    @PyMethod
    func run_callback_result(_ value: Int) throws -> Int {
        try call_back_result(value: value)
    }

    @PyMethod
    func run_callback_object(_ obj: PyPointer) throws -> PyPointer {
        try call_back_object(obj: obj)
    }

    // MARK: throwing

    @PyMethod
    func throws_plain() throws { throw FixtureError.plain }

    @PyMethod
    func throws_detailed(_ reason: String) throws -> Int { throw FixtureError.detailed(reason: reason) }

    @PyMethod
    func throws_localized() throws { throw FixtureLocalizedError() }

    @PyMethod
    func throws_described() throws { throw FixtureDescribedError() }

    @PyMethod
    func throws_nserror() throws {
        throw NSError(domain: "FixtureDomain", code: 42, userInfo: [NSLocalizedDescriptionKey: "the fixture ran out of luck"])
    }

    @PyMethod
    func throws_standard() throws { throw PyStandardException.valueError }

    @PyMethod
    func throws_lookup(_ name: String) throws { throw FixtureLookupError(name: name) }

    @PyMethod
    func throws_with_message(_ message: String) throws {
        PyStandardException.overflowError.setException(message)
        throw PyStandardException.overflowError
    }

    @PyMethod
    func take_color(_ color: FixtureColor) -> String { color.rawValue }

    @PyMethod
    func read_attribute(_ obj: PyPointer, _ name: String) throws -> PyPointer {
        try PyObject_GetAttr(obj, key: name)
    }

    @PyMethod
    func read_int_attribute(_ obj: PyPointer, _ name: String) throws -> Int {
        try PyObject_GetAttr(obj, key: name)
    }
}

/// A class whose `__init__` takes arguments and can fail.
@PyClass
final class ThrowingInitTestClass: @unchecked Sendable {

    let size: Int

    @PyInit
    init(size: Int, name: String) throws {
        guard size >= 0 else { throw FixtureError.detailed(reason: "size \(size) is negative") }
        self.size = size
    }

    @PyMethod
    func get_size() -> Int { size }
}

/// A class whose `__init__` takes one Python object and keeps it.
@PyClass
final class PointerInitTestClass: @unchecked Sendable {

    private let target: PyPointer

    @PyInit
    init(target: PyPointer) {
        self.target = target.newRef
    }

    deinit {
        target.decRef()
    }

    @PyMethod
    func get() -> PyPointer { target.newRef }
}

/// A class whose `__init__` takes one Python object that may be `None`.
@PyClass
final class OptionalPointerInitTestClass: @unchecked Sendable {

    private let target: PyPointer?

    @PyInit
    init(target: PyPointer?) {
        self.target = target?.newRef
    }

    deinit {
        target?.decRef()
    }

    @PyMethod
    func get() -> PyPointer? { target?.newRef }
}

/// A class whose `__init__` takes one Python object and can fail.
@PyClass
final class ThrowingPointerInitTestClass: @unchecked Sendable {

    private let target: PyPointer

    @PyInit
    init(object: PyPointer) throws {
        guard object != PyPointer.None else { throw FixtureError.detailed(reason: "None is not kept") }
        self.target = object.newRef
    }

    deinit {
        target.decRef()
    }

    @PyMethod
    func get() -> PyPointer { target.newRef }
}
