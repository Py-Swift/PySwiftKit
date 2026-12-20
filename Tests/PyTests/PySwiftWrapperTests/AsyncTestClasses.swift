//
//  AsyncTestClasses.swift
//  PySwiftKit
//
//  `async` methods and functions that Python awaits: a nonisolated class, a
//  main-actor class, module functions, and a class that is awaitable and an
//  async iterator itself (the `.async` base).
//
//  An `async` function runs in a Swift task, without the GIL. Whatever it
//  does with a Python object, it takes the GIL for.
//
import Foundation
@preconcurrency import CPython
@preconcurrency import PySwiftKit

@testable import PySerializing
@testable import PySwiftWrapper


/// What the async fixtures count. Read and written with the GIL held.
enum AsyncFixtureLog {
    nonisolated(unsafe) static var live = 0
    nonisolated(unsafe) static var started = 0
    nonisolated(unsafe) static var cancelled = 0
    /// Instances whose `deinit` ran on a thread that did not hold the GIL.
    nonisolated(unsafe) static var freed_without_gil = 0
}

/// `body` with the GIL held.
func withFixtureGIL<T>(_ body: () throws -> T) rethrows -> T {
    let gil = PyGILState_Ensure()
    defer { PyGILState_Release(gil) }
    return try body()
}

/// Lets go of the thread, so that the function really is resumed later.
private func pause() async {
    await Task.yield()
    try? await Task.sleep(for: .microseconds(200))
}

func fixtureIsMainThread() -> Bool { Thread.isMainThread }


@PyClass
final class AsyncTestClass: @unchecked Sendable {

    private let label: String
    /// Owned. Used with the GIL held.
    private var kept: [PyPointer] = []

    @PyInit
    init(label: String) {
        self.label = label
        AsyncFixtureLog.live += 1
    }

    deinit {
        // The last reference can be the one a coroutine held, and that has
        // to be dropped with the GIL held like any other.
        if PyGILState_Check() == 0 {
            withFixtureGIL { AsyncFixtureLog.freed_without_gil += 1 }
        }
        withFixtureGIL {
            for object in kept { object.decRef() }
            AsyncFixtureLog.live -= 1
        }
    }

    // MARK: results

    @PyMethod
    func greet(name: String) async -> String {
        await pause()
        return "\(label) greets \(name)"
    }

    @PyMethod
    func add(_ lhs: Int, _ rhs: Int) async -> Int {
        await pause()
        return lhs + rhs
    }

    /// Returns without ever suspending.
    @PyMethod
    func immediate() async -> Int { 7 }

    @PyMethod
    func nothing() async {
        await pause()
    }

    @PyMethod
    func optional_text(_ wanted: Bool) async -> String? {
        await pause()
        return wanted ? label : nil
    }

    @PyMethod
    func merge(_ lhs: [String: [Int]], _ rhs: [String: [Int]]) async -> [String: [Int]] {
        await pause()
        return lhs.merging(rhs) { $0 + $1 }
    }

    @PyMethod
    func echo(_ object: PyPointer) async -> PyPointer {
        await pause()
        return withFixtureGIL { object.newRef }
    }

    @PyMethod
    func maybe(_ object: PyPointer, _ wanted: Bool) async -> PyPointer? {
        await pause()
        return wanted ? withFixtureGIL { object.newRef } : nil
    }

    @PyMethod
    func off_main_thread() async -> Bool {
        await pause()
        return !fixtureIsMainThread()
    }

    @PyMethod
    static func squares(count: Int) async -> [Int] {
        await pause()
        return (0..<count).map { $0 * $0 }
    }

    // MARK: Python objects kept past the call

    @PyMethod
    func keep(_ object: PyPointer) async {
        await pause()
        withFixtureGIL { kept.append(object.newRef) }
    }

    @PyMethod
    func drop_all() {
        for object in kept { object.decRef() }
        kept.removeAll()
    }

    @PyMethod
    func kept_count() -> Int { kept.count }

    // MARK: errors

    @PyMethod
    func fail(reason: String) async throws {
        await pause()
        throw FixtureError.detailed(reason: reason)
    }

    @PyMethod
    func fail_at_once() async throws -> Int {
        throw PyStandardException.valueError
    }

    @PyMethod
    func fail_localized(_ object: PyPointer) async throws -> PyPointer {
        await pause()
        throw FixtureLocalizedError()
    }

    @PyMethod
    func checked(_ value: Int) async throws -> Int {
        await pause()
        guard value >= 0 else { throw PyStandardException.overflowError }
        return value
    }

    // MARK: cancellation

    /// Sleeps for `seconds`, and counts it if it is cancelled before that.
    @PyMethod
    func sleep(seconds: Double) async throws -> String {
        withFixtureGIL { AsyncFixtureLog.started += 1 }
        do {
            try await Task.sleep(for: .seconds(seconds))
        } catch {
            withFixtureGIL { AsyncFixtureLog.cancelled += 1 }
            throw error
        }
        return "slept"
    }

    /// As `sleep`, with a Python object to hold on to meanwhile.
    @PyMethod
    func sleep_holding(_ object: PyPointer, seconds: Double) async throws -> PyPointer {
        withFixtureGIL { AsyncFixtureLog.started += 1 }
        do {
            try await Task.sleep(for: .seconds(seconds))
        } catch {
            withFixtureGIL { AsyncFixtureLog.cancelled += 1 }
            throw error
        }
        return withFixtureGIL { object.newRef }
    }

    // MARK: Python callables arriving as Swift closures

    @PyMethod
    func report(action: (String) -> Void, times: Int) async {
        for index in 0..<times {
            await pause()
            action("\(label) \(index)")
        }
    }

    @PyMethod
    func report_object(action: (PyPointer) -> Void, obj: PyPointer) async {
        await pause()
        action(obj)
    }

    // MARK: Swift awaiting Python

    /// Awaits a Python awaitable, and gives Python what it gave.
    @PyMethod
    func relay(_ awaitable: PyPointer) async throws -> PyPointer {
        try await PyObject_Await(awaitable)
    }

    @PyMethod
    func relay_number(_ awaitable: PyPointer) async throws -> Int {
        try await PyObject_Await(awaitable, as: Int.self) + 1
    }

    @PyMethod
    func relay_dropping(_ awaitable: PyPointer) async throws {
        try await PyObject_Await(awaitable, as: Void.self)
    }

    /// Calls a Python `async def` function, and awaits the coroutine it returns.
    @PyMethod
    func call_and_await(_ function: PyPointer, _ argument: PyPointer) async throws -> PyPointer {
        let coroutine = try withFixtureGIL {
            guard let coroutine = PyObject_CallOneArg(function, argument) else {
                throw PyRaisedException(PyErr_GetRaisedException()!)
            }
            return coroutine
        }
        defer { withFixtureGIL { coroutine.decRef() } }
        return try await PyObject_Await(coroutine)
    }

    /// Awaits one Python awaitable after the other, and adds up what they give.
    @PyMethod
    func total(of awaitables: PyPointer) async throws -> Int {
        let count = withFixtureGIL { PyList_Size(awaitables) }
        var sum = 0
        for index in 0..<count {
            // Borrowed from the list, which the coroutine keeps alive.
            let item = withFixtureGIL { PyList_GetItem(awaitables, index)! }
            sum += try await PyObject_Await(item, as: Int.self)
        }
        return sum
    }

    // MARK: counters

    @PyMethod
    static func live_count() -> Int { AsyncFixtureLog.live }

    @PyMethod
    static func started_count() -> Int { AsyncFixtureLog.started }

    @PyMethod
    static func cancelled_count() -> Int { AsyncFixtureLog.cancelled }

    @PyMethod
    static func freed_without_gil() -> Int { AsyncFixtureLog.freed_without_gil }
}


/// A main-actor class: its `async` methods run on the main actor, so the main
/// thread has to be free to run them while Python waits.
@MainActor
@PyClass
final class MainActorAsyncTestClass {

    @PyProperty
    var label: String

    private var calls = 0

    @PyInit
    init(label: String) {
        self.label = label
    }

    @PyMethod
    func greet(name: String) async -> String {
        calls += 1
        await pause()
        return "\(label) greets \(name)"
    }

    @PyMethod
    func on_main_thread() async -> Bool {
        await pause()
        return fixtureIsMainThread()
    }

    /// Not the main actor's, although the class is.
    @PyMethod
    nonisolated func off_main_thread() async -> Bool {
        await pause()
        return !fixtureIsMainThread()
    }

    @PyMethod
    func echo(_ object: PyPointer) async -> PyPointer {
        await pause()
        return withFixtureGIL { object.newRef }
    }

    @PyMethod
    func merge(_ lhs: [String: [Int]], _ rhs: [String: [Int]]) async -> [String: [Int]] {
        await pause()
        return lhs.merging(rhs) { $0 + $1 }
    }

    @PyMethod
    func fail(reason: String) async throws {
        await pause()
        throw FixtureError.detailed(reason: reason)
    }

    /// Awaits a Python awaitable from the main actor.
    @PyMethod
    func relay(_ awaitable: PyPointer) async throws -> PyPointer {
        try await PyObject_Await(awaitable)
    }

    @PyMethod
    func call_count() -> Int { calls }
}


/// Awaitable itself, and an async iterator:
///
/// ```python
/// start = await countdown
/// async for number in countdown: ...
/// ```
@PyClass(bases: [.async])
final class AsyncCountdownTestClass: @unchecked Sendable {

    /// Used with the GIL held.
    private var remaining: Int

    @PyInit
    init(start: Int) {
        remaining = start
    }
}

extension AsyncCountdownTestClass: PyAsyncProtocol {

    func __await__(__self__: PyPointer) -> PyPointer? {
        // A coroutine is its own iterator, which is what `__await__` returns.
        let start = remaining
        return PySwiftCoroutine.new(name: "AsyncCountdownTestClass.__await__") { () async throws -> Int in
            await pause()
            return start
        }
    }

    func __anext__() -> PyPointer? {
        PySwiftCoroutine.next(name: "AsyncCountdownTestClass.__anext__") { [self] () async throws -> Int? in
            await pause()
            return withFixtureGIL {
                guard remaining > 0 else { return nil }
                remaining -= 1
                return remaining + 1
            }
        }
    }
}

/// The `.async` base with nothing implemented: what the protocol's defaults do.
@PyClass(bases: [.async])
final class AsyncDefaultsTestClass: PyAsyncProtocol {

    @PyInit
    init() {}
}
