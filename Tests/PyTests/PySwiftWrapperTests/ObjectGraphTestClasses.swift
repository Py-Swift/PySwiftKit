//
//  ObjectGraphTestClasses.swift
//  PySwiftKit
//
//  Fixtures that behave like real wrapped classes: Swift objects that keep
//  Python objects, hand out other wrapped objects, and take nested containers.
//

@preconcurrency import CPython
@preconcurrency import PySwiftKit
@testable import PySerializing
@testable import PySwiftWrapper
import Foundation

/// A node of a tree that Swift owns and Python walks.
///
/// Children are Python objects (often other nodes), so one node keeps a whole
/// subtree of wrappers alive, and letting go of the root must free all of it.
@PyClass
final class GraphNodeTestClass: PyDeserialize, @unchecked Sendable {

    /// Nodes whose Swift side is alive.
    nonisolated(unsafe) static var liveCount = 0

    /// Owned.
    private var children: [PyPointer] = []
    /// Owned values.
    private var tags: [String: PyPointer] = [:]

    @PyProperty
    var name: String

    @PyInit
    init(name: String) {
        self.name = name
        Self.liveCount += 1
    }

    deinit {
        Self.liveCount -= 1
        children.forEach { $0.decRef() }
        tags.values.forEach { $0.decRef() }
    }

    @PyMethod
    static func live_count() -> Int { liveCount }

    // MARK: children

    @PyMethod
    func add_child(_ child: PyPointer) {
        children.append(child.newRef)
    }

    /// A new node, wrapped for Python, that this node also keeps.
    @PyMethod
    func make_child(_ name: String) -> PyPointer {
        let wrapped = GraphNodeTestClass.asPyPointer(GraphNodeTestClass(name: name))
        children.append(wrapped.newRef)
        return wrapped
    }

    /// A whole subtree built in Swift: `width` children on each of `depth` levels.
    @PyMethod
    func grow(_ depth: Int, _ width: Int) {
        guard depth > 0 else { return }
        for index in 0..<width {
            let node = GraphNodeTestClass(name: "\(name).\(index)")
            node.grow(depth - 1, width)
            children.append(GraphNodeTestClass.asPyPointer(node))
        }
    }

    @PyMethod
    func child_count() -> Int { children.count }

    @PyMethod
    func child(_ index: Int) throws -> PyPointer {
        guard children.indices.contains(index) else {
            PyStandardException.indexError.setException("\(name) has \(children.count) children, there is no child \(index)")
            throw PyStandardException.indexError
        }
        return children[index].newRef
    }

    @PyMethod
    func all_children() -> [PyPointer] { children }

    @PyMethod
    func remove_children() {
        children.forEach { $0.decRef() }
        children.removeAll()
    }

    /// Takes another node as its Swift type and keeps that node's children too.
    @PyMethod
    func adopt_children_of(_ other: GraphNodeTestClass) {
        children.append(contentsOf: other.children.map(\.newRef))
    }

    /// Nodes in this subtree, counting only children that are nodes.
    @PyMethod
    func subtree_size() throws -> Int {
        var total = 1
        for child in children where PyObject_TypeCheck(child, GraphNodeTestClass.PyType) {
            total += try GraphNodeTestClass.casted(from: child).subtree_size()
        }
        return total
    }

    // MARK: tags

    @PyMethod
    func set_tag(_ key: String, _ value: PyPointer) {
        tags[key]?.decRef()
        tags[key] = value.newRef
    }

    @PyMethod
    func tag(_ key: String) -> PyPointer? {
        tags[key]?.newRef
    }

    @PyMethod
    func all_tags() -> [String: PyPointer] { tags }

    @PyMethod
    func replace_tags(_ values: PyPointer) throws {
        let kept = try [String: PyPointer].casted(from: values).mapValues(\.newRef)
        tags.values.forEach { $0.decRef() }
        tags = kept
    }

    // MARK: calling Python for every child

    /// `visit(child)` for every child, adding up what the calls return.
    @PyMethod
    func sum_children(_ visit: PyPointer) throws -> Int {
        var total = 0
        for child in children {
            guard let result = PyObject_CallOneArg(visit, child) else {
                throw PyStandardException.runtimeError
            }
            total += try Int.consumedCast(from: result)
        }
        return total
    }

    /// The children `keep(child)` is true for, as a list of `(name-or-None, child)`.
    @PyMethod
    func filter_children(_ keep: PyPointer) throws -> PyPointer {
        var kept: [PyPointer] = []
        // The tuples are made here and belong to nobody else: the list takes its
        // own references, so these go once the list is built (or the loop throws).
        defer { kept.forEach { $0.decRef() } }
        for child in children {
            guard let answer = PyObject_CallOneArg(keep, child) else {
                throw PyStandardException.runtimeError
            }
            if try Bool.consumedCast(from: answer) {
                let label: String? = PyObject_TypeCheck(child, GraphNodeTestClass.PyType)
                    ? try GraphNodeTestClass.casted(from: child).name
                    : nil
                kept.append(#PyTupleNew(label, child))
            }
        }
        return kept.pyPointer()
    }
}

/// Nested containers in and out, as arguments, results and properties.
@PyClass
final class ContainerTestClass: @unchecked Sendable {

    @PyInit
    init() {}

    deinit {
        kept.values.forEach { $0.decRef() }
    }

    // MARK: round trips

    @PyMethod
    func matrix(_ values: [[Int]]) -> [[Int]] { values }

    @PyMethod
    func table(_ values: [String: [[Int]]]) -> [String: [[Int]]] { values }

    @PyMethod
    func records(_ values: [[String: [String: [Double]]]]) -> [[String: [String: [Double]]]] { values }

    @PyMethod
    func sparse(_ values: [String: [Int?]]) -> [String: [Int?]] { values }

    @PyMethod
    func maybe_rows(_ values: [[String]?]) -> [[String]?] { values }

    @PyMethod
    func maybe_table(_ values: [String: [String]]?) -> [String: [String]]? { values }

    @PyMethod
    func names(_ values: Set<String>) -> Set<String> { values }

    @PyMethod
    func bytes(_ values: Data) -> Data { values }

    @PyMethod
    func chunks(_ values: [Data]) -> [Data] { values }

    @PyMethod
    func objects(_ values: PyPointer) throws -> [String: PyPointer] {
        try [String: PyPointer].casted(from: values)
    }

    @PyMethod
    func many(_ a: [Int], _ b: [String: [String]], _ c: PyPointer, _ d: String?, _ e: Double) -> [String: [String]] {
        var result = b
        result["a"] = a.map(String.init)
        result["d"] = [d ?? "nil"]
        result["e"] = ["\(e)"]
        return result
    }

    // MARK: building Python structures in Swift

    /// `{"rows": [(index, text, obj), …], "by_name": {text: [obj, obj]}, "first": obj}`
    @PyMethod
    func build(_ obj: PyPointer, _ count: Int) throws -> PyPointer {
        let rows = (0..<count).map { index in #PyTupleNew(index, "row \(index)", obj) }
        defer { rows.forEach { $0.decRef() } }
        let by_name = Dictionary(uniqueKeysWithValues: (0..<count).map { index in
            ("row \(index)", #PyListNew(obj, obj))
        })
        defer { by_name.values.forEach { $0.decRef() } }

        let result = PyDict_New()!
        try PyDict_SetItem(result, key: "rows", value: rows)
        try PyDict_SetItem(result, key: "by_name", value: by_name)
        try PyDict_SetItem(result, key: "first", value: obj)
        return result
    }

    /// Reads a structure made by `build` back with the keyed helpers.
    @PyMethod
    func digest(_ built: PyPointer) throws -> [String] {
        let rows: PyPointer = PySwiftKit.PyDict_GetItem(built, key: "rows")
        var texts: [String] = []
        for row in rows {
            guard let row else { continue }
            let index: Int = try PySerializing.PyTuple_GetItem(row, index: 0)
            let text: String = try PySerializing.PyTuple_GetItem(row, index: 1)
            texts.append("\(index):\(text)")
        }
        let by_name: [String: PyPointer] = try .casted(from: PySwiftKit.PyDict_GetItem(built, key: "by_name"))
        texts.append("names:\(by_name.count)")
        return texts
    }

    /// Fails half way through a nested conversion: `values` must be `{str: [[int]]}`.
    @PyMethod
    func strict_table(_ values: [String: [[Int]]]) -> Int {
        values.values.joined().joined().reduce(0, +)
    }

    // MARK: properties

    @PyProperty
    var grid: [[Double]] = []

    @PyProperty
    var index: [String: [[Int]]] = [:]

    @PyProperty
    var note: String?

    @PyProperty
    var limits: [String: Int?] = [:]

    /// Owned values.
    private var kept: [String: PyPointer] = [:]

    @PyMethod
    func keep(_ values: PyPointer) throws {
        let incoming = try [String: PyPointer].casted(from: values).mapValues(\.newRef)
        kept.values.forEach { $0.decRef() }
        kept = incoming
    }

    @PyMethod
    func kept_keys() -> [String] { kept.keys.sorted() }
}
