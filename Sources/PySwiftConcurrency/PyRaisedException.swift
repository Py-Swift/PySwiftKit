//
//  PyRaisedException.swift
//  PySwiftKit
//
@preconcurrency import CPython
import PySwiftKit

/// A Python exception, caught by Swift.
///
/// `PyObject_Await` throws it when the Python awaitable raises. If it leaves
/// a Swift `async` function that Python is awaiting, Python gets the very
/// same exception back; anywhere else it is raised again by type and text.
public final class PyRaisedException: PyException, CustomStringConvertible, @unchecked Sendable {

    /// The exception instance. Owned.
    public let exception: PyPointer

    /// What `str()` gives for the exception, read when it was caught.
    public let description: String

    /// Takes over `exception`'s reference. Call it with the GIL held.
    public init(_ exception: PyPointer) {
        self.exception = exception
        if let text = PyObject_Str(exception) {
            description = PyUnicode_AsUTF8(text).map { String(cString: $0) } ?? ""
            Py_DecRef(text)
        } else {
            PyErr_Clear()
            description = ""
        }
    }

    deinit {
        let gil = PyGILState_Ensure()
        Py_DecRef(exception)
        PyGILState_Release(gil)
    }

    /// The exception's class.
    public func pyException() -> PyPointer {
        UnsafeMutableRawPointer(Py_TYPE(exception)).assumingMemoryBound(to: PyObject.self)
    }
}
