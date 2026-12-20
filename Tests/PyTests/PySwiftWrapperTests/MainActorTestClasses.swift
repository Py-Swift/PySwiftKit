//
//  MainActorTestClasses.swift
//  PySwiftKit
//
//  A main-actor class with an initializer, methods and properties, and a
//  main-actor module that lists it. Their generated tables have to be isolated
//  to the main actor, as the declarations they are built from are.
//
@preconcurrency import CPython
@preconcurrency import PySwiftKit

@testable import PySerializing
@testable import PySwiftWrapper


@MainActor
@PyClass
final class MainActorMethodTestClass {

    static var live_count = 0

    @PyProperty
    var label: String

    // nonisolated(unsafe): `deinit` is not on the main actor, and it has to
    // give these references back.
    @PyProperty
    nonisolated(unsafe) var payload: PyPointer?

    nonisolated(unsafe) private var kept: [PyPointer] = []

    @PyInit
    init(label: String) {
        self.label = label
        Self.live_count += 1
    }

    deinit {
        payload?.decRef()
        for object in kept { object.decRef() }
        MainActor.assumeIsolated { Self.live_count -= 1 }
    }

    @PyMethod
    func greet(name: String) -> String { "\(label) greets \(name)" }

    @PyMethod
    func keep(_ object: PyPointer) {
        kept.append(object.newRef)
    }

    @PyMethod
    func drop_all() {
        for object in kept { object.decRef() }
        kept.removeAll()
    }

    @PyMethod
    func kept_count() -> Int { kept.count }

    @PyMethod
    func echo(_ object: PyPointer) -> PyPointer { object.newRef }

    @PyMethod
    func merge(_ lhs: [String: [Int]], _ rhs: [String: [Int]]) -> [String: [Int]] {
        lhs.merging(rhs) { $0 + $1 }
    }

    @PyMethod
    func fail(reason: String) throws {
        throw FixtureError.detailed(reason: reason)
    }

    @PyMethod
    static func live() -> Int { live_count }
}


@MainActor
@PyModule
struct MainActorTesterModule: @preconcurrency PyModuleProtocol {

    @PyFunction
    static func main_echo(_ obj: PyPointer) -> PyPointer { obj.newRef }

    @PyFunction
    static func main_total(_ values: [String: [Int]]) -> Int { values.values.joined().reduce(0, +) }

    @PyFunction
    static func main_fail(_ reason: String) throws { throw FixtureError.detailed(reason: reason) }

    @PyFunction
    static func main_async_total(_ values: [String: [Int]]) async -> Int {
        await Task.yield()
        return values.values.joined().reduce(0, +)
    }

    @PyFunction
    static func main_async_on_main_thread() async -> Bool {
        await Task.yield()
        return fixtureIsMainThread()
    }

    static let py_classes: [any (PyClassProtocol & AnyObject).Type] = [
        MainActorMethodTestClass.self,
        MainActorSlotTestClass.self,
        MainActorAsyncTestClass.self
    ]
}
