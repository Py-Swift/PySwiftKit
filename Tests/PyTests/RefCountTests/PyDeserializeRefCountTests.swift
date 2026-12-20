//
//  PyDeserializeRefCountTests.swift
//  PySwiftKit
//
//  Python -> Swift: reading a value out of a Python object borrows it. The
//  object, and everything inside it, keeps the reference count it had.
//

import XCTest
@preconcurrency import CPython
@testable import PySwiftKit
@testable import PySerializing

private enum Flavor: String, PyDeserialize {
    case vanilla
}

private final class SwiftBox: PyDeserialize {}

@MainActor
final class PyDeserializeRefCountTests: XCTestCase {

    private let big = 1 << 40

    /// Both `casted(from:)` and `casted(unsafe:)` must leave `object` as they found it.
    private func assertBorrowed<T: PyDeserialize>(
        _ type: T.Type,
        from object: PyPointer,
        file: StaticString = #filePath,
        line: UInt = #line
    ) throws {
        try XCTAssertRefCount(object, "\(T.self).casted(from:)", file: file, line: line) {
            for _ in 0..<8 { _ = try T.casted(from: object) }
        }
        try XCTAssertRefCount(object, "\(T.self).casted(unsafe:)", file: file, line: line) {
            for _ in 0..<8 { _ = try T.casted(unsafe: object) }
        }
        XCTAssertNoPyError("\(T.self)", file: file, line: line)
    }

    func test_integers_borrow() throws {
        try initPy()
        try withGIL {
            let wide = self.big.pyPointer()
            try self.assertBorrowed(Int.self, from: wide)
            try self.assertBorrowed(Int64.self, from: wide)
            try self.assertBorrowed(UInt.self, from: wide)
            try self.assertBorrowed(UInt64.self, from: wide)
            try self.assertBorrowed(Int?.self, from: wide)
            XCTAssertSoleOwner(wide)

            let medium = 1_000_000.pyPointer()
            try self.assertBorrowed(Int32.self, from: medium)
            try self.assertBorrowed(UInt32.self, from: medium)
            XCTAssertSoleOwner(medium)

            let narrow = 30_000.pyPointer()
            try self.assertBorrowed(Int16.self, from: narrow)
            try self.assertBorrowed(UInt16.self, from: narrow)
            XCTAssertSoleOwner(narrow)

            let tiny = 100.pyPointer()
            try self.assertBorrowed(Int8.self, from: tiny)
            try self.assertBorrowed(UInt8.self, from: tiny)
            tiny.decRef()
        }
    }

    func test_integers_that_do_not_fit_throw_and_leave_no_python_error() throws {
        try initPy()
        try withGIL {
            // 2**70: too wide for any fixed-width Swift integer.
            let huge = PyLong_FromString("1180591620717411303424", nil, 10)!
            let negative = (-5).pyPointer()
            try XCTAssertRefCount(huge, "integers that do not fit") {
                XCTAssertThrowsError(try Int.casted(from: huge))
                XCTAssertThrowsError(try Int64.casted(from: huge))
                XCTAssertThrowsError(try Int32.casted(from: huge))
                XCTAssertThrowsError(try UInt.casted(from: huge))
                XCTAssertThrowsError(try UInt64.casted(from: huge))
                XCTAssertNoPyError("an integer that does not fit must not leave a Python error behind")
            }
            XCTAssertThrowsError(try UInt.casted(from: negative))
            XCTAssertThrowsError(try UInt64.casted(from: negative))
            XCTAssertNoPyError("a negative value for an unsigned type must not leave a Python error behind")
            XCTAssertSoleOwner(huge)
            negative.decRef()
        }
    }

    func test_floats_and_strings_borrow() throws {
        try initPy()
        try withGIL {
            let number = Double(1234.5).pyPointer()
            try self.assertBorrowed(Double.self, from: number)
            try self.assertBorrowed(Float.self, from: number)
            try self.assertBorrowed(CGFloat.self, from: number)
            XCTAssertSoleOwner(number)

            let text = "vanilla".pyPointer()
            try self.assertBorrowed(String.self, from: text)
            try self.assertBorrowed(Substring.self, from: text)
            try self.assertBorrowed(Flavor.self, from: text)
            try self.assertBorrowed(String?.self, from: text)
            XCTAssertSoleOwner(text)

            let url = "file:///tmp/pyswiftkit".pyPointer()
            try self.assertBorrowed(URL.self, from: url)
            XCTAssertSoleOwner(url)
        }
    }

    func test_array_borrows_the_list_and_its_elements() throws {
        try initPy()
        try withGIL {
            let list = (0..<16).map { self.big + $0 }.pyPointer()
            try self.assertBorrowed([Int].self, from: list)
            for index in 0..<16 {
                XCTAssertEqual(Py_REFCNT(PyList_GetItem(list, index)), 1, "element \(index)")
            }
            XCTAssertSoleOwner(list)
        }
    }

    func test_dictionary_borrows_the_dict_and_its_contents() throws {
        try initPy()
        try withGIL {
            let dict = Dictionary(uniqueKeysWithValues: (0..<16).map { ("key \($0) of \(self.big)", self.big + $0) }).pyPointer()
            try self.assertBorrowed([String: Int].self, from: dict)
            var position = 0
            var key: PyPointer?
            var value: PyPointer?
            while PyDict_Next(dict, &position, &key, &value) == 1 {
                XCTAssertEqual(Py_REFCNT(key), 1, "key")
                XCTAssertEqual(Py_REFCNT(value), 1, "value")
            }
            XCTAssertSoleOwner(dict)
        }
    }

    func test_dictionary_of_PyPointers_borrows_its_values() throws {
        try initPy()
        try withGIL {
            let probe = makeProbe()
            let dict = PyDict_New()!
            PyDict_SetItemString(dict, "probe", probe)
            try XCTAssertRefCount(probe, "[String: PyPointer].casted(from:)") {
                let values = try [String: PyPointer].casted(from: dict)
                XCTAssertEqual(values["probe"], probe)
            }
            dict.decRef()
            XCTAssertSoleOwner(probe)
        }
    }

    func test_set_borrows_the_set_and_its_elements() throws {
        try initPy()
        try withGIL {
            let set = PySet_New(nil)!
            var members: [PyPointer] = []
            for offset in 0..<16 {
                let member = (self.big + offset).pyPointer()
                PySet_Add(set, member)
                members.append(member)
            }
            try self.assertBorrowed(Set<Int>.self, from: set)
            for member in members {
                XCTAssertEqual(Py_REFCNT(member), 2, "one reference in the set, one here")
                member.decRef()
            }
            XCTAssertSoleOwner(set)
        }
    }

    func test_data_borrows_bytes_bytearray_and_memoryview() throws {
        try initPy()
        try withGIL {
            let payload = Data((0..<64).map { UInt8($0) })

            let bytes = payload.pyPointer()
            try self.assertBorrowed(Data.self, from: bytes)
            XCTAssertEqual(try Data.casted(from: bytes), payload)

            let bytearray = PyByteArray_FromObject(bytes)!
            try self.assertBorrowed(Data.self, from: bytearray)
            XCTAssertEqual(try Data.casted(from: bytearray), payload)
            XCTAssertSoleOwner(bytearray)

            // A memoryview keeps its exporter alive: reading through the view
            // must not give that reference away.
            let view = PyMemoryView_FromObject(bytes)!
            let withView = Py_REFCNT(bytes)
            try self.assertBorrowed(Data.self, from: view)
            XCTAssertEqual(try Data.casted(from: view), payload)
            XCTAssertEqual(Py_REFCNT(bytes), withView, "the view still holds its exporter")
            XCTAssertSoleOwner(view)
            XCTAssertSoleOwner(bytes)
        }
    }

    func test_date_and_range_borrow() throws {
        try initPy()
        try withGIL {
            let date = Date(timeIntervalSince1970: 1_700_000_000).pyPointer()
            try self.assertBorrowed(Date.self, from: date)
            try self.assertBorrowed(DateComponents.self, from: date)
            XCTAssertSoleOwner(date)

            let stamp = Double(1_700_000_000).pyPointer()
            try self.assertBorrowed(Date.self, from: stamp)
            XCTAssertSoleOwner(stamp)

            let range = (3..<self.big).pyPointer()
            try self.assertBorrowed(Range<Int>.self, from: range)
            try self.assertBorrowed(ClosedRange<Int>.self, from: range)
            XCTAssertSoleOwner(range)
        }
    }

    func test_class_cast_does_not_retain_or_release() throws {
        try initPy()
        try withGIL {
            weak var weakBox: SwiftBox?
            let wrapper = _PySwiftObject_New(RefCountTestClass.PyType)!
            do {
                let box = SwiftBox()
                weakBox = box
                wrapper.withMemoryRebound(to: PySwiftObject.self, capacity: 1) { object in
                    object.pointee.swift_ptr = Unmanaged.passUnretained(box).toOpaque()
                }
                try XCTAssertRefCount(wrapper, "class casted(from:)") {
                    for _ in 0..<8 {
                        XCTAssertTrue(try SwiftBox.casted(from: wrapper) === box)
                        XCTAssertTrue(try SwiftBox.casted(unsafe: wrapper) === box)
                        XCTAssertTrue(SwiftBox.unsafeUnpacked(wrapper) === box)
                    }
                }
                XCTAssertNotNil(weakBox, "casting must not release the Swift object")
                wrapper.withMemoryRebound(to: PySwiftObject.self, capacity: 1) { object in
                    object.pointee.swift_ptr = nil
                }
            }
            XCTAssertNil(weakBox, "casting must not leave a retain on the Swift object")
            wrapper.decRef()
        }
    }

    // MARK: failures

    func test_failed_casts_borrow_and_leave_no_python_error() throws {
        try initPy()
        try withGIL {
            let text = "not a number \(self.big)".pyPointer()
            let list = [self.big, self.big + 1].pyPointer()
            try XCTAssertRefCount(text, "failed casts of a str") {
                XCTAssertThrowsError(try Int.casted(from: text))
                XCTAssertThrowsError(try UInt.casted(from: text))
                XCTAssertThrowsError(try Double.casted(from: text))
                XCTAssertThrowsError(try Bool.casted(from: text))
                XCTAssertThrowsError(try [Int].casted(from: text))
                XCTAssertThrowsError(try [String: Int].casted(from: text))
                XCTAssertThrowsError(try Set<Int>.casted(from: text))
                XCTAssertThrowsError(try Data.casted(from: text))
                XCTAssertThrowsError(try Range<Int>.casted(from: text))
                XCTAssertThrowsError(try Flavor.casted(from: text))
            }
            try XCTAssertRefCount(list, "failed casts of a list") {
                XCTAssertThrowsError(try String.casted(from: list))
                XCTAssertThrowsError(try [String].casted(from: list))
                XCTAssertThrowsError(try Date.casted(from: list))
            }
            XCTAssertEqual(Py_REFCNT(PyList_GetItem(list, 0)), 1)
            XCTAssertNoPyError("a failed cast must not leave a Python error behind")
            XCTAssertSoleOwner(text)
            XCTAssertSoleOwner(list)
        }
    }

    func test_consumedCast_takes_the_reference() throws {
        try initPy()
        try withGIL {
            let number = self.big.pyPointer()
            // Each block hands over one reference; consumedCast must use it up.
            try XCTAssertRefCount(number, "consumedCast(from:)") {
                XCTAssertEqual(try Int.consumedCast(from: number.newRef), self.big)
            }
            try XCTAssertRefCount(number, "consumedCast(unsafe:)") {
                XCTAssertEqual(try Int.consumedCast(unsafe: number.newRef), self.big)
            }
            try XCTAssertRefCount(number, "consumedCast(from:) that throws") {
                XCTAssertThrowsError(try String.consumedCast(from: number.newRef))
            }
            XCTAssertSoleOwner(number)
            XCTAssertNoPyError()
        }
    }
}
