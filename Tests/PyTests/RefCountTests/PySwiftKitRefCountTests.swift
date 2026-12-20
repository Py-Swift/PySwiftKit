//
//  PySwiftKitRefCountTests.swift
//  PySwiftKit
//
//  The helper calls of PySwiftKit and PySerializing: which ones hand out a
//  new reference, which ones borrow, and that none of them drops or keeps
//  a reference it should not.
//

import XCTest
@preconcurrency import CPython
@testable import PySwiftKit
@testable import PySerializing

@MainActor
final class PySwiftKitRefCountTests: XCTestCase {

    private let big = 1 << 40

    /// A Python object with a `probe` attribute and an `amount` attribute.
    private func makeHolder(probe: PyPointer, amount: PyPointer) -> PyPointer {
        let box = PyDict_New()!
        defer { box.decRef() }
        runPython("class Holder: pass\nbox['holder'] = Holder()", ["box": box])
        let holder = PyDict_GetItemString(box, "holder")!.newRef
        _ = PyObject_SetAttrString(holder, "probe", probe)
        _ = PyObject_SetAttrString(holder, "amount", amount)
        return holder
    }

    func test_PyObject_GetAttr_returns_a_new_reference() throws {
        try initPy()
        try withGIL {
            let probe = makeProbe()
            let amount = self.big.pyPointer()
            let holder = self.makeHolder(probe: probe, amount: amount)

            try XCTAssertRefCount(probe, changesBy: 1, "PyObject_GetAttr") {
                XCTAssertEqual(try PyObject_GetAttr(holder, key: "probe"), probe)
            }
            probe.decRef()
            try XCTAssertRefCount(amount, "PyObject_GetAttr<T>") {
                let value: Int = try PyObject_GetAttr(holder, key: "amount")
                XCTAssertEqual(value, self.big)
            }
            XCTAssertRefCount(holder, "PyObject_HasAttr") {
                XCTAssertTrue(PyObject_HasAttr(holder, "probe"))
                XCTAssertFalse(PyObject_HasAttr(holder, "missing"))
            }
            XCTAssertNoPyError()
            holder.decRef()
            XCTAssertSoleOwner(probe)
            XCTAssertSoleOwner(amount)
        }
    }

    func test_optionalAttr_returns_a_new_reference_or_nil() throws {
        try initPy()
        withGIL {
            let probe = makeProbe()
            let amount = self.big.pyPointer()
            let holder = self.makeHolder(probe: probe, amount: amount)

            XCTAssertRefCount(probe, changesBy: 1, "optionalAttr of an attribute that exists") {
                XCTAssertEqual(holder.optionalAttr("probe"), probe)
            }
            probe.decRef()
            XCTAssertRefCount(holder, "optionalAttr of a missing attribute") {
                XCTAssertNil(holder.optionalAttr("missing"))
            }
            XCTAssertNoPyError()
            holder.decRef()
            XCTAssertSoleOwner(probe)
            XCTAssertSoleOwner(amount)
        }
    }

    func test_failed_attribute_lookups_keep_the_counts() throws {
        try initPy()
        try withGIL {
            let probe = makeProbe()
            let amount = self.big.pyPointer()
            let holder = self.makeHolder(probe: probe, amount: amount)

            try XCTAssertRefCount(holder, "failed attribute lookups") {
                XCTAssertThrowsError(try PyObject_GetAttr(holder, key: "missing") as PyPointer)
                XCTAssertThrowsError(try PyObject_GetAttr(holder, key: "missing") as Int)
                // The AttributeError refers to `holder`; it is kept until the
                // next error, both by Python (sys.last_exc) and for re-raising.
                forgetLastPyError()
            }
            try XCTAssertRefCount(probe, "attribute of the wrong type") {
                XCTAssertThrowsError(try PyObject_GetAttr(holder, key: "probe") as Int)
            }
            PyErr_Clear()
            holder.decRef()
            XCTAssertSoleOwner(probe)
            XCTAssertSoleOwner(amount)
        }
    }

    func test_PyDict_GetItem_borrows() throws {
        try initPy()
        try withGIL {
            let dict = PyDict_New()!
            let probe = makeProbe()
            let amount = self.big.pyPointer()
            PyDict_SetItemString(dict, "probe", probe)
            PyDict_SetItemString(dict, "amount", amount)

            XCTAssertRefCount(probe, "PyDict_GetItem") {
                XCTAssertEqual(PyDict_GetItem(dict, key: "probe"), probe)
            }
            try XCTAssertRefCount(amount, "PyDict_GetItem<T>") {
                for _ in 0..<8 {
                    let value: Int = try PyDict_GetItem(dict, key: "amount")
                    XCTAssertEqual(value, self.big)
                }
            }
            XCTAssertEqual(Py_REFCNT(amount), 2, "one reference in the dict, one here")
            try XCTAssertRefCount(dict, "PyDict_GetItem<T> of a missing key") {
                XCTAssertThrowsError(try PyDict_GetItem(dict, key: "missing") as Int)
            }
            PyErr_Clear()
            dict.decRef()
            XCTAssertSoleOwner(probe)
            XCTAssertSoleOwner(amount)
        }
    }

    func test_PyTuple_GetItem_borrows() throws {
        try initPy()
        try withGIL {
            let tuple = PyTuple_New(2)!
            let probe = makeProbe()
            let amount = self.big.pyPointer()
            PyTuple_SetItem(tuple, 0, probe.newRef)
            PyTuple_SetItem(tuple, 1, amount.newRef)

            try XCTAssertRefCount(probe, "PyTuple_GetItem") {
                XCTAssertEqual(try PyTuple_GetItem(tuple, index: 0), probe)
            }
            try XCTAssertRefCount(amount, "PyTuple_GetItem<T>") {
                for _ in 0..<8 {
                    let value: Int = try PyTuple_GetItem(tuple, index: 1)
                    XCTAssertEqual(value, self.big)
                }
            }
            try XCTAssertRefCount(tuple, "PyTuple_GetItem past the end") {
                XCTAssertThrowsError(try PyTuple_GetItem(tuple, index: 5) as PyPointer)
                XCTAssertThrowsError(try PyTuple_GetItem(tuple, index: 5) as Int)
            }
            PyErr_Clear()
            tuple.decRef()
            XCTAssertSoleOwner(probe)
            XCTAssertSoleOwner(amount)
        }
    }

    func test_castedTo_borrows() throws {
        try initPy()
        try withGIL {
            let amount = self.big.pyPointer()
            try XCTAssertRefCount(amount, "castedTo") {
                let value: Int = try amount.castedTo()
                XCTAssertEqual(value, self.big)
            }
            XCTAssertSoleOwner(amount)
        }
    }

    func test_newRef_and_decRef_are_one_reference_each() throws {
        try initPy()
        withGIL {
            let probe = makeProbe()
            XCTAssertRefCount(probe, changesBy: 1, "newRef") { _ = probe.newRef }
            XCTAssertRefCount(probe, changesBy: -1, "decRef") { probe.decRef() }
            XCTAssertSoleOwner(probe)
        }
    }

    func test_PythonObject_holds_exactly_one_reference() throws {
        try initPy()
        withGIL {
            let probe = makeProbe()
            XCTAssertRefCount(probe, "PythonObject(_:)") {
                let object = PythonObject(probe)
                XCTAssertEqual(Py_REFCNT(probe), 1 + spareRefs + 1)
                _ = consume object
            }
            XCTAssertRefCount(probe, "PythonObject(consume:)") {
                let object = PythonObject(consume: probe.newRef)
                XCTAssertEqual(Py_REFCNT(probe), 1 + spareRefs + 1)
                _ = consume object
            }
            XCTAssertSoleOwner(probe)
        }
    }

    func test_PyRange_new_is_a_new_reference() throws {
        try initPy()
        try withGIL {
            XCTAssertSoleOwner(try PyRange_new(start: 3, stop: self.big), "PyRange_new")
            XCTAssertNoPyError()
        }
    }

    func test_PyImport_hands_out_the_cached_object() throws {
        try initPy()
        withGIL {
            guard let first = PyImport(from: "collections", import_name: "OrderedDict") else {
                return XCTFail("collections.OrderedDict did not import")
            }
            XCTAssertRefCount(first, "repeated PyImport") {
                for _ in 0..<8 {
                    XCTAssertEqual(PyImport(from: "collections", import_name: "OrderedDict"), first)
                }
            }
            XCTAssertNoPyError()
        }
    }

    func test_withGIL_releases_the_GIL_when_the_body_throws() throws {
        try initPy()
        XCTAssertThrowsError(try withGIL { throw PyStandardException.valueError })
        XCTAssertTrue(PyGIL_Released(), "withGIL must give the GIL back when its body throws")
        XCTAssertThrowsError(try withAutoGIL { throw PyStandardException.valueError })
        XCTAssertTrue(PyGIL_Released(), "withAutoGIL must give the GIL back when its body throws")
    }
}

/// Raising a Swift error as a Python exception must not touch the reference
/// count of the exception class.
@MainActor
final class PyExceptionRefCountTests: XCTestCase {

    private struct AppError: PyException {
        let type: PyPointer
        func pyException() -> PyPointer { type }
    }

    private enum PlainError: Error { case failed }

    func test_raising_keeps_the_exception_class_count() throws {
        try initPy()
        withGIL {
            // A class made at run time: mortal, unlike the built-in exceptions.
            let type = PyErr_NewException("pyswiftkit_tests.AppError", nil, nil)!
            let error = AppError(type: type)

            XCTAssertRefCount(type, "pyExceptionError with nothing pending") {
                for _ in 0..<8 {
                    error.pyExceptionError()
                    XCTAssertNotNil(PyErr_Occurred())
                    PyErr_Clear()
                }
            }
            XCTAssertRefCount(type, "pyExceptionError with an error already pending") {
                for _ in 0..<8 {
                    PyErr_SetString(type, "already raised")
                    error.pyExceptionError()
                    PyErr_Clear()
                }
            }
            XCTAssertRefCount(type, "triggerError / raiseException") {
                for _ in 0..<8 {
                    error.triggerError("triggered")
                    PyErr_Clear()
                    error.raiseException(exc: type, "raised")
                    PyErr_Clear()
                }
            }
            type.decRef() // a class refers to itself, so it has no "only owner" to check
            XCTAssertNoPyError()
        }
    }

    func test_any_swift_error_can_be_raised() throws {
        try initPy()
        withGIL {
            for _ in 0..<8 {
                PlainError.failed.anyErrorException()
                XCTAssertNotNil(PyErr_Occurred(), "a Swift error must become a Python exception")
                PyErr_Clear()
            }
            PyStandardException.valueError.setException("explicit")
            XCTAssertNotNil(PyErr_Occurred())
            PyErr_Clear()
        }
    }
}
