//
//  NumericTestClass.swift
//  PySwiftKit
//
@preconcurrency import CPython
@preconcurrency import PySwiftKit

@testable import PySerializing
@testable import PySwiftWrapper


@PyClass(bases: [.number])
final class NumericTestClass {
    
    @PyInit
    init(value: String) {}
}


extension NumericTestClass: PyNumberProtocol {
    func nb_add(_ other: PyPointer) -> PyPointer? {
        (try! Int.casted(from: other) + 5).pyPointer()
    }
    
    func nb_subtract(_ other: PyPointer) -> PyPointer? {
        (14 - (try! Int.casted(from: other))).pyPointer()
    }
    
    func nb_multiply(_ other: PyPointer) -> PyPointer? {
        (try! Int.casted(from: other) * 3).pyPointer()
    }
    
    func nb_true_divide(_ other: PyPointer) -> PyPointer? {
        (15 / (try! Int.casted(from: other))).pyPointer()
    }
}




@PyModule
struct PySwiftTesterModule: PyModuleProtocol {
    
    @PyFunction
    static func module_echo(_ obj: PyPointer) -> PyPointer { obj.newRef }
    
    @PyFunction
    static func module_maybe(_ obj: PyPointer, _ wanted: Bool) -> PyPointer? { wanted ? obj.newRef : nil }
    
    @PyFunction
    static func module_total(_ values: [String: [Int]]) -> Int { values.values.joined().reduce(0, +) }
    
    @PyFunction
    static func module_fail(_ reason: String) throws { throw FixtureError.detailed(reason: reason) }
    
    @PyFunction
    static func module_async_echo(_ obj: PyPointer) async -> PyPointer {
        await Task.yield()
        return withFixtureGIL { obj.newRef }
    }
    
    @PyFunction
    static func module_async_total(_ values: [String: [Int]]) async -> Int {
        await Task.yield()
        return values.values.joined().reduce(0, +)
    }
    
    @PyFunction
    static func module_async_fail(_ reason: String) async throws {
        await Task.yield()
        throw FixtureError.detailed(reason: reason)
    }
    
    @PyFunction
    static func module_async_ready() async -> String { "ready" }
    
    static let py_classes: [any (PyClassProtocol & AnyObject).Type] = [
        NumericTestClass.self,
        PropertyTestClass.self,
        RefCountTestClass.self,
        ThrowingInitTestClass.self,
        GraphNodeTestClass.self,
        ContainerTestClass.self,
        SequenceTestClass.self,
        ClosureTestClass.self,
        PointerInitTestClass.self,
        OptionalPointerInitTestClass.self,
        ThrowingPointerInitTestClass.self,
        AsyncTestClass.self,
        AsyncCountdownTestClass.self,
        AsyncDefaultsTestClass.self
    ]
}
