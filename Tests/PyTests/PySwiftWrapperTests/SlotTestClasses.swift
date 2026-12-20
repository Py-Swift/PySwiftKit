//
//  SlotTestClasses.swift
//  PySwiftKit
//
//  Fixtures for the type slots (`len()`, indexing, `in`, `+`, `str()`,
//  `hash()`) and for Swift closures that call Python.
//

@preconcurrency import CPython
@preconcurrency import PySwiftKit
@testable import PySerializing
@testable import PySwiftWrapper
import Foundation

/// A Python sequence whose items Swift owns.
@PyClass(bases: [.sequence, .str, .hash])
final class SequenceTestClass: PySequenceProtocol, PyStrProtocol, PyHashable, @unchecked Sendable {

    /// Owned.
    private var items: [PyPointer] = []

    @PyInit
    init() {}

    deinit {
        items.forEach { $0.decRef() }
    }

    @PyMethod
    func append(_ item: PyPointer) {
        items.append(item.newRef)
    }

    @PyMethod
    func clear() {
        items.forEach { $0.decRef() }
        items.removeAll()
    }

    func __len__() -> Int { items.count }

    func __getitem__(_ i: Int) -> PyPointer? {
        guard items.indices.contains(i) else {
            PyStandardException.indexError.setException("index \(i) is out of range")
            return nil
        }
        return items[i].newRef
    }

    func __setitem__(_ i: Int, _ item: PyPointer?) -> Int32 {
        guard items.indices.contains(i), let item else {
            PyStandardException.indexError.setException("index \(i) is out of range")
            return -1
        }
        items[i].decRef()
        items[i] = item.newRef
        return 0
    }

    func __contains__(_ item: PyPointer?) -> Int32 {
        items.contains { $0 == item } ? 1 : 0
    }

    func __add__(_ other: PyPointer?) -> PyPointer? {
        var all = items
        if let other { all.append(other) }
        return all.pyPointer()
    }

    func __mul__(_ n: Int) -> PyPointer? {
        (0..<max(n, 0)).flatMap { _ in items }.pyPointer()
    }

    func __iadd__(_ item: PyPointer?) -> PyPointer? {
        PyStandardException.typeError.setException("SequenceTestClass does not support +=")
        return nil
    }

    func __imul__(_ n: Int) -> PyPointer? {
        PyStandardException.typeError.setException("SequenceTestClass does not support *=")
        return nil
    }

    func __str__() -> String { "SequenceTestClass with \(items.count) items" }

    func __hash__() -> Int { items.count }
}

/// Swift closures made from Python callables, and Python called through them.
@PyClass
final class ClosureTestClass: @unchecked Sendable {

    /// Owned.
    private var target: PyPointer?

    @PyInit
    init() {}

    deinit {
        target?.decRef()
    }

    // MARK: Python callables arriving as Swift closures

    @PyMethod
    func call_with_text(action: (String) -> Void) {
        action("from swift")
    }

    @PyMethod
    func call_with_object(action: (PyPointer) -> Void, obj: PyPointer) {
        action(obj)
    }

    @PyMethod
    func call_many(action: (Int, String) -> Void, times: Int) {
        for index in 0..<times {
            action(index, "call \(index)")
        }
    }

    // MARK: closures Swift makes over a Python callable it keeps

    @PyMethod
    func set_target(_ target: PyPointer) {
        self.target?.decRef()
        self.target = target.newRef
    }

    @PyMethod
    func through_closure(_ obj: PyPointer, _ text: String) {
        guard let target else { return }
        let call: (PyPointer, String) -> Void = #PyCallable_V<PyPointer, String>(target)
        call(obj, text)
    }

    @PyMethod
    func through_closure_object(_ obj: PyPointer) -> PyPointer {
        guard let target else { return .None }
        let call: (PyPointer) -> PyPointer = #PyCallable_P<PyPointer>(target)
        return call(obj)
    }

    /// A closure that is called once and then lets go of the callable itself.
    @PyMethod
    func through_closure_once(_ callable: PyPointer, _ text: String) {
        let call: (String) -> Void = #PyCallable_V<String>(callable, once: true)
        call(text)
    }

    @PyMethod
    func through_closure_result(_ value: Int) throws -> Int {
        guard let target else { return 0 }
        let call: (Int) throws -> Int = #PyCallable_R<Int, Int>(target)
        return try call(value)
    }
}

/// A main-actor class with the `str`, `repr`, `hash` and iterator slots.
@MainActor
@PyClass(bases: [.str, .repr, .hash, .iterator])
final class MainActorSlotTestClass: @MainActor PyStrProtocol, @MainActor PyHashable, @MainActor PyIteratorProtocol {

    var count: Int
    private var cursor = 0

    init(count: Int) {
        self.count = count
    }

    func __str__() -> String { "MainActorSlotTestClass(\(count))" }

    func __repr__() -> String { "<MainActorSlotTestClass count=\(count)>" }

    func __hash__() -> Int { count }

    func __iter__(__self__: PyPointer) -> PyPointer? {
        cursor = 0
        return __self__.newRef
    }

    func __next__() -> PyPointer? {
        guard cursor < count else { return nil }
        defer { cursor += 1 }
        return cursor.pyPointer()
    }
}
