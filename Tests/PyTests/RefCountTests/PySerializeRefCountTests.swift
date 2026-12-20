//
//  PySerializeRefCountTests.swift
//  PySwiftKit
//
//  Swift -> Python: `pyPointer()` hands back a new reference that only the
//  caller owns, and containers are the only owners of what they hold.
//

import XCTest
@preconcurrency import CPython
@testable import PySwiftKit
@testable import PySerializing
@testable import PySwiftWrapper

private enum Flavor: String, PySerialize {
    case vanilla = "vanilla-flavor-raw-value"
}

/// `value.pyPointer()` through the protocol, as generic code reaches it.
private func serialized<T: PySerialize>(_ value: T) -> PyPointer {
    value.pyPointer()
}

/// The elements of a set, each as a new reference.
private func elements(ofSet set: PyPointer) -> [PyPointer] {
    var result: [PyPointer] = []
    guard let iterator = PyObject_GetIter(set) else { return result }
    while let next = PyIter_Next(iterator) {
        result.append(next)
    }
    Py_DecRef(iterator)
    return result
}

@MainActor
final class PySerializeRefCountTests: XCTestCase {

    // Values big enough that CPython keeps no shared copy of them.
    private let big = 1 << 40

    func test_integers_are_new_references() throws {
        try initPy()
        withGIL {
            XCTAssertSoleOwner(self.big.pyPointer(), "Int")
            XCTAssertSoleOwner(Int64(self.big).pyPointer(), "Int64")
            XCTAssertSoleOwner(Int32(1_000_000).pyPointer(), "Int32")
            XCTAssertSoleOwner(Int16(30_000).pyPointer(), "Int16")
            XCTAssertSoleOwner(UInt(self.big).pyPointer(), "UInt")
            XCTAssertSoleOwner(UInt64(self.big).pyPointer(), "UInt64")
            XCTAssertSoleOwner(UInt32(1_000_000).pyPointer(), "UInt32")
            XCTAssertSoleOwner(UInt16(60_000).pyPointer(), "UInt16")
            // Small values are CPython's shared small ints: just make sure they convert.
            Int8(100).pyPointer().decRef()
            UInt8(200).pyPointer().decRef()
            XCTAssertNoPyError()
        }
    }

    func test_floats_are_new_references() throws {
        try initPy()
        withGIL {
            XCTAssertSoleOwner(Double(1234.5).pyPointer(), "Double")
            XCTAssertSoleOwner(Float(1234.5).pyPointer(), "Float")
            XCTAssertSoleOwner(CGFloat(1234.5).pyPointer(), "CGFloat")
            XCTAssertNoPyError()
        }
    }

    func test_strings_are_new_references() throws {
        try initPy()
        withGIL {
            let text = "a string nobody else holds \(self.big)"
            XCTAssertSoleOwner(text.pyPointer(), "String")
            XCTAssertSoleOwner(text.dropFirst(2).pyPointer(), "Substring")
            XCTAssertSoleOwner(Flavor.vanilla.pyPointer(), "RawRepresentable")
            XCTAssertNoPyError()
        }
    }

    func test_bool_and_none_are_the_singletons() throws {
        try initPy()
        withGIL {
            XCTAssertEqual(true.pyPointer(), .True)
            XCTAssertEqual(false.pyPointer(), .False)
            XCTAssertEqual(Optional<Int>.none.pyPointer(), .None)
            XCTAssertSoleOwner(Optional(self.big).pyPointer(), "Optional.some")
            XCTAssertNoPyError()
        }
    }

    func test_foundation_types_are_new_references() throws {
        try initPy()
        withGIL {
            XCTAssertSoleOwner(Data((0..<64).map { UInt8($0) }).pyPointer(), "Data")
            XCTAssertSoleOwner(Date().pyPointer(), "Date")
            XCTAssertSoleOwner(URL(fileURLWithPath: "/tmp/pyswiftkit-\(self.big)").pyPointer(), "URL")
            XCTAssertSoleOwner((3..<self.big).pyPointer(), "Range")
            XCTAssertSoleOwner((3...self.big).pyPointer(), "ClosedRange")
            XCTAssertNoPyError()
        }
    }

    func test_array_owns_its_elements() throws {
        try initPy()
        withGIL {
            let list = (0..<32).map { self.big + $0 }.pyPointer()
            XCTAssertEqual(PyList_Size(list), 32)
            for index in 0..<32 {
                XCTAssertEqual(Py_REFCNT(PyList_GetItem(list, index)), 1, "element \(index)")
            }
            XCTAssertSoleOwner(list, "[Int]")

            let strings = (0..<32).map { "element \($0) of \(self.big)" }.pyPointer()
            for index in 0..<32 {
                XCTAssertEqual(Py_REFCNT(PyList_GetItem(strings, index)), 1, "element \(index)")
            }
            XCTAssertSoleOwner(strings, "[String]")
            XCTAssertNoPyError()
        }
    }

    func test_dictionary_owns_its_keys_and_values() throws {
        try initPy()
        withGIL {
            let source = Dictionary(uniqueKeysWithValues: (0..<32).map { ("key \($0) of \(self.big)", self.big + $0) })
            let dict = source.pyPointer()
            XCTAssertEqual(PyDict_Size(dict), 32)
            var position = 0
            var key: PyPointer?
            var value: PyPointer?
            while PyDict_Next(dict, &position, &key, &value) == 1 {
                XCTAssertEqual(Py_REFCNT(key), 1, "key")
                XCTAssertEqual(Py_REFCNT(value), 1, "value")
            }
            XCTAssertSoleOwner(dict, "[String: Int]")
            XCTAssertNoPyError()
        }
    }

    func test_set_owns_its_elements() throws {
        try initPy()
        withGIL {
            let set = Set((0..<32).map { self.big + $0 }).pyPointer()
            XCTAssertEqual(PySet_Size(set), 32)
            for element in elements(ofSet: set) {
                // one reference held by the set, one by this loop
                XCTAssertEqual(Py_REFCNT(element), 2, "set element")
                Py_DecRef(element)
            }
            XCTAssertSoleOwner(set, "Set<Int>")

            let strings = Set((0..<32).map { "member \($0) of \(self.big)" }).pyPointer()
            for element in elements(ofSet: strings) {
                XCTAssertEqual(Py_REFCNT(element), 2, "set element")
                Py_DecRef(element)
            }
            XCTAssertSoleOwner(strings, "Set<String>")
            XCTAssertNoPyError()
        }
    }

    // MARK: PyPointer as a PySerialize value

    func test_pyPointer_of_a_PyPointer_is_a_new_reference() throws {
        try initPy()
        withGIL {
            let probe = makeProbe()
            XCTAssertRefCount(probe, changesBy: 1, "PyPointer.pyPointer()") {
                _ = probe.pyPointer()
            }
            probe.decRef() // the one pyPointer() returned
            XCTAssertRefCount(probe, changesBy: 1, "PyPointer?.pyPointer()") {
                _ = Optional(probe).pyPointer()
            }
            probe.decRef()
            XCTAssertRefCount(probe, changesBy: 1, "generic PyPointer.pyPointer()") {
                _ = serialized(probe)
            }
            probe.decRef()
            XCTAssertSoleOwner(probe)
        }
    }

    func test_array_of_PyPointers_takes_its_own_references() throws {
        try initPy()
        withGIL {
            let probe = makeProbe()
            XCTAssertRefCount(probe, "[PyPointer] round trip") {
                let list = [probe, probe, probe].pyPointer()
                XCTAssertEqual(Py_REFCNT(probe), 1 + spareRefs + 3, "the list holds three references")
                list.decRef()
            }
            XCTAssertSoleOwner(probe)
        }
    }

    func test_dictionary_of_PyPointers_takes_its_own_references() throws {
        try initPy()
        withGIL {
            let probe = makeProbe()
            XCTAssertRefCount(probe, "[String: PyPointer] round trip") {
                let dict = ["a": probe, "b": probe].pyPointer()
                XCTAssertEqual(Py_REFCNT(probe), 1 + spareRefs + 2, "the dict holds two references")
                dict.decRef()
            }
            XCTAssertRefCount(probe, "generic [String: PyPointer] round trip") {
                let dict = serialized(["a": probe, "b": probe])
                XCTAssertEqual(Py_REFCNT(probe), 1 + spareRefs + 2, "the dict holds two references")
                dict.decRef()
            }
            XCTAssertSoleOwner(probe)
        }
    }

    func test_list_and_tuple_literals_take_their_own_references() throws {
        try initPy()
        withGIL {
            let probe = makeProbe()
            XCTAssertRefCount(probe, "#PyListNew round trip") {
                let list = #PyListNew(probe, self.big, "text")
                XCTAssertEqual(PyList_Size(list), 3)
                XCTAssertEqual(Py_REFCNT(PyList_GetItem(list, 1)), 1)
                XCTAssertEqual(Py_REFCNT(list), 1)
                list.decRef()
            }
            XCTAssertRefCount(probe, "#PyTupleNew round trip") {
                let tuple = #PyTupleNew(probe, self.big, "text")
                XCTAssertEqual(PyTuple_Size(tuple), 3)
                XCTAssertEqual(Py_REFCNT(PyTuple_GetItem(tuple, 1)), 1)
                XCTAssertEqual(Py_REFCNT(tuple), 1)
                tuple.decRef()
            }
            XCTAssertSoleOwner(probe)
        }
    }

    // MARK: setters that take a PySerialize value

    func test_PyObject_SetAttr_leaves_one_reference_with_the_object() throws {
        try initPy()
        runPython("class Holder: pass\nholder = Holder()\nresult['holder'] = holder", ["result": holderBox])
        withGIL {
            let holder = PyDict_GetItemString(self.holderBox, "holder")!
            let probe = makeProbe()
            XCTAssertRefCount(probe, changesBy: 1, "PyObject_SetAttr(value: PyPointer)") {
                PyObject_SetAttr(holder, key: "probe", value: probe)
            }
            XCTAssertRefCount(probe, changesBy: -1, "dropping the attribute") {
                _ = PyObject_SetAttrString(holder, "probe", .None)
            }
            PyObject_SetAttr(holder, key: "number", value: self.big)
            let number = PyObject_GetAttrString(holder, "number")!
            XCTAssertEqual(Py_REFCNT(number), 2, "one reference with the object, one here")
            number.decRef()
            XCTAssertSoleOwner(probe)
            XCTAssertNoPyError()
        }
    }

    func test_PyDict_SetItem_leaves_one_reference_with_the_dict() throws {
        try initPy()
        try withGIL {
            let dict = PyDict_New()!
            let probe = makeProbe()
            try XCTAssertRefCount(probe, changesBy: 1, "PyDict_SetItem(value: PyPointer)") {
                try PyDict_SetItem(dict, key: "probe", value: probe)
            }
            try PyDict_SetItem(dict, key: "number", value: self.big)
            XCTAssertEqual(Py_REFCNT(PyDict_GetItemString(dict, "number")), 1)
            XCTAssertRefCount(probe, changesBy: -1, "releasing the dict") {
                dict.decRef()
            }
            XCTAssertSoleOwner(probe)
            XCTAssertNoPyError()
        }
    }

    func test_PyTuple_SetItem_leaves_one_reference_with_the_tuple() throws {
        try initPy()
        try withGIL {
            let tuple = PyTuple_New(2)!
            let probe = makeProbe()
            try XCTAssertRefCount(probe, changesBy: 1, "PyTuple_SetItem(value: PyPointer)") {
                try PyTuple_SetItem(tuple, index: 0, value: probe)
            }
            try PyTuple_SetItem(tuple, index: 1, value: self.big)
            XCTAssertEqual(Py_REFCNT(PyTuple_GetItem(tuple, 1)), 1, "the tuple is the only owner")
            XCTAssertRefCount(probe, changesBy: -1, "releasing the tuple") {
                tuple.decRef()
            }
            XCTAssertSoleOwner(probe)
            XCTAssertNoPyError()
        }
    }

    /// Carries the holder object out of `runPython`.
    private lazy var holderBox: PyPointer = {
        let gil = PyGILState_Ensure()
        defer { PyGILState_Release(gil) }
        return PyDict_New()!
    }()
}
